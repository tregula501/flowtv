import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:meta/meta.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/utils/logger.dart';
import 'connection_gate.dart';

/// Lightweight view of a network interface for IP picking. Used so the
/// picker logic can be unit-tested without depending on `dart:io`'s
/// `NetworkInterface`.
typedef NetworkInterfaceView = ({String name, List<String> ipv4Addresses});

/// Result of [pickWifiInterface]: the chosen interface plus a list of
/// per-interface scores, suitable for diagnostic logging.
typedef WifiPickResult = ({
  NetworkInterfaceView? chosen,
  List<({NetworkInterfaceView iface, int score, bool rejected})> scored,
});

// Negative-name patterns: interfaces whose names start with any of these
// are rejected outright (cellular, virtual, tunnel, etc).
const _kRejectedNamePrefixes = <String>[
  'lo',
  'docker',
  'veth',
  'rmnet',
  'dummy',
  'ifb',
  'tun',
  'ppp',
  'bond',
];

// Positive-name patterns: strong indicator that an interface is the
// physical Wi-Fi or Ethernet adapter we want.
const _kPositiveNamePrefixes = <String>[
  'wlan',
  'wlp',
  'en',
  'eth',
  'wifi',
];

bool _isRejectedName(String name) {
  final lower = name.toLowerCase();
  for (final prefix in _kRejectedNamePrefixes) {
    if (lower.startsWith(prefix)) return true;
  }
  return false;
}

bool _isPositiveName(String name) {
  final lower = name.toLowerCase();
  for (final prefix in _kPositiveNamePrefixes) {
    if (lower.startsWith(prefix)) return true;
  }
  return false;
}

bool _isRfc1918(String ip) {
  final parts = ip.split('.');
  if (parts.length != 4) return false;
  final o1 = int.tryParse(parts[0]);
  final o2 = int.tryParse(parts[1]);
  if (o1 == null || o2 == null) return false;
  if (o1 == 10) return true;
  if (o1 == 172 && o2 >= 16 && o2 <= 31) return true;
  if (o1 == 192 && o2 == 168) return true;
  return false;
}

/// Pick the interface most likely to be the LAN Wi-Fi/Ethernet adapter.
///
/// Scoring (only applied to non-rejected interfaces):
/// - +100 if the name starts with `wlan`/`wlp`/`en`/`eth`/`wifi`.
/// - +50 if the interface has at least one RFC1918 IPv4 address.
///
/// Rejected by name prefix (case-insensitive): `lo`, `docker`, `veth`,
/// `rmnet`, `dummy`, `ifb`, `tun`, `ppp`, `bond`.
///
/// Returns the highest-scoring interface. Ties are broken by preferring
/// an interface that has an RFC1918 address; remaining ties resolve by
/// lexicographic name order. Returns `null` if no interface scores > 0
/// (caller may fall back to a different strategy).
@visibleForTesting
WifiPickResult pickWifiInterface(List<NetworkInterfaceView> interfaces) {
  final scored = <({NetworkInterfaceView iface, int score, bool rejected})>[];

  for (final iface in interfaces) {
    if (_isRejectedName(iface.name)) {
      scored.add((iface: iface, score: 0, rejected: true));
      continue;
    }
    var score = 0;
    if (_isPositiveName(iface.name)) score += 100;
    if (iface.ipv4Addresses.any(_isRfc1918)) score += 50;
    scored.add((iface: iface, score: score, rejected: false));
  }

  final candidates =
      scored.where((s) => !s.rejected && s.score > 0).toList();
  if (candidates.isEmpty) {
    return (chosen: null, scored: scored);
  }

  candidates.sort((a, b) {
    // Primary: higher score wins.
    final byScore = b.score.compareTo(a.score);
    if (byScore != 0) return byScore;
    // Secondary: prefer the one with an RFC1918 address.
    final aPrivate = a.iface.ipv4Addresses.any(_isRfc1918);
    final bPrivate = b.iface.ipv4Addresses.any(_isRfc1918);
    if (aPrivate != bPrivate) return bPrivate ? 1 : -1;
    // Tertiary: lexicographic name order for determinism.
    return a.iface.name.compareTo(b.iface.name);
  });

  return (chosen: candidates.first.iface, scored: scored);
}

/// A local HTTP server that turns a remote MPEG-TS live stream into
/// Chromecast-compatible HLS.
///
/// Pipeline (all heavy lifting done by the bundled ffmpeg subprocess, off
/// the Dart event loop):
///
///   upstream HTTPS TS  ──Dart HttpClient──▶  ffmpeg stdin
///   ffmpeg  ─(-c:v copy, AC-3→AAC)─▶  live HLS files on disk
///   Dart HTTP server   ──serves m3u8 + segments──▶  Chromecast
///
/// Why a subprocess instead of hand-rolled Dart TS munging:
/// - ffmpeg produces standards-correct HLS (PCR/PTS/keyframe segmentation,
///   accurate EXTINF), which the Cast receiver's player handles natively.
/// - AC-3 is transcoded to AAC, so audio actually plays (Cast's Default
///   Media Receiver cannot decode AC-3).
/// - Running in a separate OS process means muxing/transcoding never blocks
///   the HTTP server that feeds the Chromecast — eliminating the segment-fetch
///   stalls that caused constant stuttering.
/// - Dart owns the upstream socket, so it transparently follows the provider's
///   HTTPS→HTTP signed redirect and reconnects when the provider drops the
///   connection (the main cause of casts dying after a while).
class HlsProxyService {
  HlsProxyService._()
      : _wifiIp = _getWifiIp,
        _launchFfmpeg = _launchBundledFfmpeg,
        _tempDir = getTemporaryDirectory,
        _gate = ConnectionGate.instance,
        _timing = const HlsProxyTiming();

  /// A proxy with its surroundings replaced: [launchFfmpeg] starts a process
  /// that reads MPEG-TS from stdin and writes `live.m3u8` and its segments to
  /// the working directory it is given.
  @visibleForTesting
  HlsProxyService.forTesting({
    required Future<Process?> Function(List<String> args, String workingDir)
        launchFfmpeg,
    required Directory tempDir,
    required ConnectionGate gate,
    HlsProxyTiming timing = const HlsProxyTiming(),
  })  : _gate = gate,
        _wifiIp = (() async => '127.0.0.1'),
        _launchFfmpeg = launchFfmpeg,
        _tempDir = (() async => tempDir),
        _timing = timing;

  static HlsProxyService? _instance;
  static HlsProxyService get instance => _instance ??= HlsProxyService._();

  static const _packageName = 'io.github.tregula501.flowtv';

  final Future<String?> Function() _wifiIp;
  final Future<Process?> Function(List<String> args, String workingDir)
      _launchFfmpeg;
  final Future<Directory> Function() _tempDir;
  final HlsProxyTiming _timing;
  final ConnectionGate _gate;

  /// Whether the last stream could not be served because the provider had no
  /// connection to spare.
  bool get wasRefused => _wasRefused;
  bool _wasRefused = false;

  /// Called when a stream that was being served has ended for good: the channel
  /// stopped sending, or ffmpeg keeps crashing. Not called after [stop].
  void Function()? onFailed;

  _ProxySession? _session;

  bool get isRunning => _session != null;

  /// Serve [tsStreamUrl] as HLS. Returns the address for the receiver once
  /// there is something to play, or null if the channel cannot be served or
  /// another [start] or [stop] came in between.
  Future<String?> start(String tsStreamUrl) async {
    final current = _session;
    if (current != null && current.url == tsStreamUrl) {
      return await current.ready ? current.hlsUrl : null;
    }

    // Taking the slot before anything else is awaited makes the newest call
    // win, whatever the older ones are waiting for.
    final session = _session = _ProxySession(
      url: tsStreamUrl,
      launchFfmpeg: _launchFfmpeg,
      timing: _timing,
      gate: _gate,
    );
    session.onFailed = () {
      if (!identical(_session, session)) return;
      _session = null;
      _wasRefused = session.isRefused;
      onFailed?.call();
    };

    await current?.close();
    if (await session.open(_wifiIp, _tempDir)) return session.hlsUrl;

    if (identical(_session, session)) {
      _session = null;
      _wasRefused = session.isRefused;
    }
    await session.close();
    return null;
  }

  Future<void> stop() async {
    final session = _session;
    _session = null;
    await session?.close();
  }

  /// Locate the bundled ffmpeg binary (shipped as `libffmpeg.so` in the
  /// app's native library directory so Android allows executing it).
  static Future<String?> _resolveFfmpegPath() async {
    if (!Platform.isAndroid) return null;
    try {
      final pm = await Process.run('pm', ['path', _packageName]);
      if (pm.exitCode != 0) {
        AppLogger.error('HLS proxy: `pm path` failed (${pm.exitCode})');
        return null;
      }
      final firstLine = (pm.stdout as String)
          .split('\n')
          .map((l) => l.trim())
          .firstWhere((l) => l.startsWith('package:'), orElse: () => '');
      final apkPath = firstLine.replaceFirst('package:', '');
      if (apkPath.isEmpty) return null;
      final libDir = apkPath.replaceFirst('/base.apk', '/lib/arm64');
      final ffmpeg = File('$libDir/libffmpeg.so');
      if (await ffmpeg.exists()) return ffmpeg.path;
      AppLogger.error('HLS proxy: libffmpeg.so not found at ${ffmpeg.path}');
    } catch (e) {
      AppLogger.error('HLS proxy: ffmpeg path resolution failed — $e');
    }
    return null;
  }

  static Future<Process?> _launchBundledFfmpeg(
    List<String> args,
    String workingDir,
  ) async {
    final ffmpeg = await _resolveFfmpegPath();
    if (ffmpeg == null) return null;
    // Run with the HLS dir as cwd so ffmpeg writes segments and playlist there
    // and emits bare (relative) URIs in the manifest.
    return Process.start(ffmpeg, args, workingDirectory: workingDir);
  }

  // ---------------------------------------------------------------------------
  // Network
  // ---------------------------------------------------------------------------

  static Future<String?> _getWifiIp() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
      );

      final views = <NetworkInterfaceView>[
        for (final iface in interfaces)
          (
            name: iface.name,
            ipv4Addresses: [
              for (final a in iface.addresses)
                if (!a.isLoopback) a.address,
            ],
          ),
      ];

      final result = pickWifiInterface(views);

      final summary = result.scored
          .map(
            (s) => '${s.iface.name}'
                '${s.iface.ipv4Addresses.isEmpty ? "" : "=${s.iface.ipv4Addresses.join(",")}"}'
                '${s.rejected ? "[rejected]" : "[score=${s.score}]"}',
          )
          .join('; ');

      if (result.chosen != null && result.chosen!.ipv4Addresses.isNotEmpty) {
        final addr = result.chosen!.ipv4Addresses.first;
        AppLogger.info(
          'HLS proxy: Using IP $addr (${result.chosen!.name}). '
          'Interfaces: $summary',
        );
        return addr;
      }

      AppLogger.error(
        'HLS proxy: No interface scored as Wi-Fi/Ethernet. '
        'Falling back to first non-loopback IPv4. Interfaces: $summary',
      );
      for (final iface in interfaces) {
        final name = iface.name.toLowerCase();
        if (name.contains('lo') && !name.contains('wl')) continue;
        if (name.contains('docker') || name.contains('veth')) continue;
        for (final addr in iface.addresses) {
          if (!addr.isLoopback) {
            AppLogger.warning(
              'HLS proxy: Fallback IP ${addr.address} (${iface.name})',
            );
            return addr.address;
          }
        }
      }
    } catch (e) {
      AppLogger.error('HLS proxy: Failed to get WiFi IP — $e');
    }
    return null;
  }
}

/// How patient the proxy is.
class HlsProxyTiming {
  const HlsProxyTiming({
    this.ready = const Duration(seconds: 40),
    this.answer = const Duration(seconds: 20),
    this.stall = const Duration(seconds: 8),
    this.stuck = const Duration(seconds: 10),
    this.stuckBytes = 500 * 1000,
    this.startSegments = 5,
    this.giveUp = const Duration(seconds: 60),
    this.healthy = const Duration(seconds: 60),
    this.retry = const Duration(seconds: 1),
  });

  /// How long a channel may take until there is something to play.
  final Duration ready;

  /// How long the provider may take to answer a request. Some start the channel
  /// first.
  final Duration answer;

  /// How long a stream may go silent before its connection is replaced.
  final Duration stall;

  /// How long ffmpeg may produce nothing although it has been given at least
  /// [stuckBytes]. The hardware encoder of a Fire tablet hangs now and then when
  /// it is started, and works when it is started again.
  final Duration stuck;
  final int stuckBytes;

  /// How many segments there have to be before the receiver is told to start.
  /// They are the reserve it lives on: it plays as fast as new ones arrive.
  final int startSegments;

  /// How long to keep going without producing any new video.
  final Duration giveUp;

  /// How long ffmpeg has to run for its earlier crashes to be forgotten.
  final Duration healthy;

  /// Base delay between two connection attempts.
  final Duration retry;
}

/// Everything that belongs to one stream being served: the connection to the
/// provider, the ffmpeg process, the files and the web server. Nothing is
/// shared between sessions, so an old one that is still winding down cannot
/// touch a new one.
class _ProxySession {
  _ProxySession({
    required this.url,
    required Future<Process?> Function(List<String> args, String workingDir)
        launchFfmpeg,
    required HlsProxyTiming timing,
    required ConnectionGate gate,
  })  : _launchFfmpeg = launchFfmpeg,
        _gate = gate,
        _timing = timing;

  // HLS shape, for the player that Google's receiver has used since 2026
  // (Shaka). It stays as far behind the live edge as HOLD-BACK says. Without
  // that tag it takes three segments, or fewer if there are not that many when
  // it starts. An older TV cannot keep up with a reserve of a few seconds: it
  // plays for half a second, runs dry, and gives up after some repetitions.
  //
  // The player before that one needed the opposite. It put the sound far behind
  // the picture unless the list was cut to about 10s.
  static const _segmentSeconds = 2;
  static const _listSize = 12;
  static const _holdBackSeconds = 10;

  static const _maxFfmpegRestarts = 3;

  // Upstream providers commonly reject empty/unknown User-Agents.
  static const _userAgent = 'VLC/3.0.20 LibVLC/3.0.20';

  static final _segmentPattern = RegExp(r'^/seg_\d+\.ts$');
  static final _segmentRefPattern = RegExp(r'seg_\d+\.ts');

  /// The folders of the sessions that are alive.
  static final _liveDirs = <String>{};

  final String url;
  final Future<Process?> Function(List<String> args, String workingDir)
      _launchFfmpeg;
  final HlsProxyTiming _timing;
  final ConnectionGate _gate;

  /// Whether the last attempt found all connections of the account in use.
  bool isRefused = false;

  void Function()? onFailed;

  final _ready = Completer<bool>();
  final _closing = Completer<void>();
  String? _ip;
  HttpServer? _server;
  Directory? _dir;
  HttpClient? _client;

  Process? _ffmpeg;
  final _ffmpegAge = Stopwatch();
  int _ffmpegRestarts = 0;

  Timer? _outputCheck;

  /// What ffmpeg has been given since it last produced something.
  int _bytesSinceOutput = 0;

  /// Whether the stream could be served. Completes when that is decided.
  Future<bool> get ready => _ready.future;

  String get hlsUrl => 'http://$_ip:${_server?.port}/live.m3u8';

  bool get _isClosed => _closing.isCompleted;

  // ---------------------------------------------------------------------------
  // Lifecycle
  // ---------------------------------------------------------------------------

  Future<bool> open(
    Future<String?> Function() wifiIp,
    Future<Directory> Function() tempDir,
  ) async {
    var opened = false;
    try {
      opened = await _open(wifiIp, tempDir);
    } catch (e) {
      AppLogger.error('HLS proxy: Failed to start — $e');
    }
    if (!_ready.isCompleted) _ready.complete(opened);
    return opened;
  }

  Future<bool> _open(
    Future<String?> Function() wifiIp,
    Future<Directory> Function() tempDir,
  ) async {
    _ip = await wifiIp();
    if (_isClosed) return false;
    if (_ip == null) {
      AppLogger.error('HLS proxy: Could not determine WiFi IP');
      return false;
    }

    final base = Directory('${(await tempDir()).path}/cast_hls');
    await base.create(recursive: true);
    final dir = _dir = await base.createTemp('s');
    _liveDirs.add(dir.path);
    await _deleteLeftovers(base);
    if (_isClosed) {
      await _deleteFiles();
      return false;
    }

    final server = _server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
    if (_isClosed) {
      await server.close(force: true);
      return false;
    }
    AppLogger.info(
        'HLS proxy: Listening on 0.0.0.0:${server.port} (WiFi IP: $_ip)');
    server.listen(_handleRequest);

    if (!await _startFfmpeg()) return false;

    _watchOutput(dir);
    unawaited(_fetchLoop());

    if (!await _waitForManifest(dir)) {
      if (!_isClosed) {
        AppLogger.error('HLS proxy: ffmpeg did not produce a playable manifest');
      }
      return false;
    }
    AppLogger.info('HLS proxy: Ready — $hlsUrl');
    return true;
  }

  Future<void> close() async {
    if (_isClosed) return;
    _closing.complete();
    if (!_ready.isCompleted) _ready.complete(false);

    _outputCheck?.cancel();
    // Closing the client aborts the stream being pumped into ffmpeg.
    _client?.close(force: true);
    _killFfmpeg();
    await _server?.close(force: true);
    await _deleteFiles();
    AppLogger.info('HLS proxy: Stopped');
  }

  /// The stream is over. Clean up and tell the owner, unless it was never
  /// served in the first place: then [open] reports it.
  Future<void> _fail(String reason) async {
    if (_isClosed) return;
    AppLogger.error('HLS proxy: Giving up — $reason');
    final wasServing = _ready.isCompleted;
    await close();
    if (wasServing) onFailed?.call();
  }

  Future<void> _deleteFiles() async {
    final dir = _dir;
    if (dir == null) return;
    _liveDirs.remove(dir.path);
    try {
      await dir.delete(recursive: true);
    } catch (_) {
      // Still in use by a dying ffmpeg. The next cast deletes it.
    }
  }

  /// Delete what casts have left behind that were killed with the app.
  static Future<void> _deleteLeftovers(Directory base) async {
    try {
      await for (final entry in base.list()) {
        if (!_liveDirs.contains(entry.path)) await entry.delete(recursive: true);
      }
    } catch (e) {
      AppLogger.warning('HLS proxy: Could not delete old files — $e');
    }
  }

  /// Give up when no new video comes out any more, whatever the reason: a dead
  /// channel, a provider that answers with something else, a stuck ffmpeg.
  void _watchOutput(Directory dir) {
    final playlist = File('${dir.path}/live.m3u8');
    final sinceNewVideo = Stopwatch()..start();
    var last = '';
    final interval =
        (_timing.stuck < _timing.giveUp ? _timing.stuck : _timing.giveUp) ~/ 10;
    _outputCheck = Timer.periodic(interval, (_) async {
      try {
        final segments = _segmentRefPattern
            .allMatches(await playlist.readAsString())
            .map((m) => m[0])
            .join();
        if (segments != last) {
          last = segments;
          sinceNewVideo.reset();
          _bytesSinceOutput = 0;
        }
      } catch (_) {
        // Not there yet, or being written.
      }
      if (sinceNewVideo.elapsed >= _timing.giveUp) {
        await _fail('no new video for ${_timing.giveUp.inSeconds}s');
      } else if (sinceNewVideo.elapsed >= _timing.stuck &&
          _ffmpegAge.elapsed >= _timing.stuck &&
          _bytesSinceOutput >= _timing.stuckBytes) {
        AppLogger.warning('HLS proxy: ffmpeg is stuck');
        _bytesSinceOutput = 0;
        // Its exit handler starts another one.
        _ffmpeg?.kill(ProcessSignal.sigkill);
      }
    });
  }

  /// Wait, but no longer than this session lives.
  Future<void> _pause(Duration duration) =>
      Future.any([Future<void>.delayed(duration), _closing.future]);

  // ---------------------------------------------------------------------------
  // ffmpeg
  // ---------------------------------------------------------------------------

  static List<String> _ffmpegArgs({required bool resume}) => [
        '-hide_banner',
        '-loglevel', 'warning',
        '-fflags', '+genpts',
        '-analyzeduration', '3000000',
        '-probesize', '3000000',
        '-f', 'mpegts',
        '-i', 'pipe:0',
        '-map', '0:v:0',
        '-map', '0:a:0?',
        // Hardware H.264 encode, capped at 30fps. Re-encoding instead of
        // copying gives a controlled 2s GOP (`-g 60` @ 30fps), which the tight
        // live window needs: copying would tie segments to the broadcast's ~4s
        // GOP. Stays A/V-synced (~2.6x realtime on the Fire HD 10).
        '-c:v', 'h264_mediacodec',
        '-vf', 'fps=30',
        '-b:v', '6M',
        '-g', '60',
        '-c:a', 'aac',
        '-b:a', '160k',
        '-ac', '2',
        '-ar', '48000',
        '-max_muxing_queue_size', '1024',
        '-f', 'hls',
        '-hls_time', '$_segmentSeconds',
        '-hls_list_size', '$_listSize',
        // MPEG-TS segments. fMP4 was tried but the "Stream TV" Default Media
        // Receiver refuses to render it (loads init + a few fragments then
        // black-screens, regardless of codec/profile). TS is the only format
        // this receiver actually plays. program_date_time gives absolute time
        // anchors to help its demuxer align audio/video.
        '-hls_flags',
        // After a restart, carry on with the segment numbers the receiver
        // already knows. Starting over at 0 confuses it.
        '${resume ? 'append_list+' : ''}'
            'delete_segments+omit_endlist+independent_segments+program_date_time',
        '-hls_segment_type', 'mpegts',
        '-hls_allow_cache', '0',
        // Keep a few more than the list shows, for a receiver that is late.
        '-hls_delete_threshold', '4',
        '-hls_segment_filename', 'seg_%d.ts',
        'live.m3u8',
      ];

  Future<bool> _startFfmpeg() async {
    final Process process;
    try {
      final launched = await _launchFfmpeg(
        _ffmpegArgs(resume: _ffmpegRestarts > 0),
        _dir!.path,
      );
      if (launched == null) {
        AppLogger.error('HLS proxy: ffmpeg binary not found — cannot cast');
        return false;
      }
      process = launched;
    } catch (e) {
      AppLogger.error('HLS proxy: ffmpeg launch failed — $e');
      return false;
    }
    if (_isClosed) {
      process.kill(ProcessSignal.sigkill);
      return false;
    }

    _ffmpeg = process;
    _ffmpegAge
      ..reset()
      ..start();
    AppLogger.info('HLS proxy: ffmpeg started');

    // stdout is unused but must be drained so the process never blocks on a
    // full pipe. Writing to a process that has died reports an error on `done`.
    unawaited(process.stdout.drain<void>().catchError((_) {}));
    unawaited(process.stdin.done.then<void>((_) {}, onError: (_) {}));
    process.stderr
        .transform(const SystemEncoding().decoder)
        .transform(const LineSplitter())
        .where((line) => line.trim().isNotEmpty)
        .listen((line) => AppLogger.info('HLS proxy: ffmpeg: ${line.trim()}'));

    unawaited(process.exitCode.then((code) {
      if (_isClosed || !identical(_ffmpeg, process)) return;
      AppLogger.warning('HLS proxy: ffmpeg exited (code=$code)');
      _ffmpeg = null;
      _restartFfmpeg();
    }));
    return true;
  }

  Future<void> _restartFfmpeg() async {
    if (_ffmpegAge.elapsed >= _timing.healthy) _ffmpegRestarts = 0;
    if (_ffmpegRestarts >= _maxFfmpegRestarts) {
      return _fail('ffmpeg crashed $_maxFfmpegRestarts times');
    }
    _ffmpegRestarts++;
    AppLogger.info('HLS proxy: Restarting ffmpeg (attempt $_ffmpegRestarts)');
    await _pause(const Duration(milliseconds: 500));
    if (_isClosed) return;
    if (!await _startFfmpeg()) await _fail('ffmpeg could not be restarted');
  }

  void _killFfmpeg() {
    final process = _ffmpeg;
    _ffmpeg = null;
    process?.kill(ProcessSignal.sigkill);
  }

  // ---------------------------------------------------------------------------
  // Upstream fetch (Dart owns the socket: TLS, redirects, reconnect)
  // ---------------------------------------------------------------------------

  Future<void> _fetchLoop() async {
    var failures = 0;

    while (!_isClosed) {
      final ffmpeg = _ffmpeg;
      if (ffmpeg == null) {
        // ffmpeg is restarting
        await _pause(const Duration(milliseconds: 300));
        continue;
      }

      // One client per attempt. Closing it is the only way to be sure that every
      // connection it has opened is gone, also those after a redirect. The
      // provider would count them and refuse the next one.
      final client = _client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 10);
      try {
        final address = Uri.parse(url);
        final request = await client.getUrl(address);
        if (_isClosed) return;
        request.followRedirects = true;
        request.maxRedirects = 5;
        request.headers.set(HttpHeaders.userAgentHeader, _userAgent);
        final response = await request.close().timeout(_timing.answer);

        if (response.statusCode < 200 || response.statusCode >= 300) {
          isRefused = false;
          throw HttpException('status ${response.statusCode}');
        }
        if (response.redirects.isNotEmpty) {
          _gate.learn(address);
        } else if (_gate.isNotice(address)) {
          // Not the channel, but a video that says so. Keep it off the TV.
          isRefused = true;
          throw const HttpException('all connections are in use');
        }
        isRefused = false;
        AppLogger.info('HLS proxy: Upstream connected');

        // addStream honors backpressure and leaves stdin open when the stream
        // ends, so the same ffmpeg survives reconnects.
        var receivedAny = false;
        await ffmpeg.stdin.addStream(_untilBroken(response).map((data) {
          receivedAny = true;
          _bytesSinceOutput += data.length;
          return data;
        }));
        if (_isClosed) return;
        AppLogger.warning('HLS proxy: Upstream ended — reconnecting');
        failures = receivedAny ? 0 : failures + 1;
      } catch (e) {
        if (_isClosed) return;
        AppLogger.error('HLS proxy: Upstream/pipe error — $e; reconnecting');
        failures++;
      } finally {
        client.close(force: true);
      }
      await _pause(
          failures == 0 ? _timing.retry ~/ 2 : _timing.retry * min(failures, 5));
    }
  }

  /// The body of [response] up to the point where it ends, breaks or goes
  /// silent.
  ///
  /// All three have to look like a normal end. An error passed into a process's
  /// stdin closes it, and ffmpeg quits.
  Stream<List<int>> _untilBroken(Stream<List<int>> response) => response
      .timeout(_timing.stall, onTimeout: (sink) {
        AppLogger.warning('HLS proxy: Upstream went silent');
        sink.close();
      })
      .transform(StreamTransformer.fromHandlers(
        handleError: (error, _, sink) {
          AppLogger.warning('HLS proxy: Upstream broke off — $error');
          sink.close();
        },
      ));

  // ---------------------------------------------------------------------------
  // Readiness
  // ---------------------------------------------------------------------------

  Future<bool> _waitForManifest(Directory dir) async {
    final manifest = File('${dir.path}/live.m3u8');
    final waited = Stopwatch()..start();

    while (waited.elapsed < _timing.ready && !_isClosed) {
      try {
        if (await manifest.exists()) {
          final text = await manifest.readAsString();
          if (_segmentRefPattern.allMatches(text).length >=
              _timing.startSegments) {
            return !_isClosed;
          }
        }
      } catch (_) {
        // manifest mid-write; retry
      }
      await _pause(const Duration(milliseconds: 250));
    }
    return false;
  }

  // ---------------------------------------------------------------------------
  // HTTP serving
  // ---------------------------------------------------------------------------

  void _addCorsHeaders(HttpResponse response) {
    response.headers
      ..set('Access-Control-Allow-Origin', '*')
      ..set('Access-Control-Allow-Methods', 'GET, OPTIONS')
      ..set('Access-Control-Allow-Headers',
          'Content-Type, Range, User-Agent, X-Requested-With, '
          'If-Modified-Since, Cache-Control')
      ..set('Access-Control-Expose-Headers', 'Content-Length, Content-Range');
  }

  Future<void> _handleRequest(HttpRequest request) async {
    final path = request.uri.path;

    if (request.method == 'OPTIONS') {
      _addCorsHeaders(request.response);
      request.response
        ..statusCode = HttpStatus.noContent
        ..close();
      return;
    }

    final from = request.connectionInfo?.remoteAddress.address ?? '?';
    AppLogger.debug('HLS proxy: ${request.method} $path from $from');

    if (path == '/live.m3u8') {
      await _serveFile(
        request,
        'live.m3u8',
        ContentType('application', 'x-mpegurl'),
        cacheControl: 'no-cache, no-store',
      );
    } else if (_segmentPattern.hasMatch(path)) {
      await _serveFile(
        request,
        path.substring(1), // strip leading '/'
        ContentType('video', 'mp2t'),
        cacheControl: 'no-cache',
      );
    } else {
      request.response
        ..statusCode = HttpStatus.notFound
        ..close();
    }
  }

  /// ffmpeg writes this tag only for low latency streams.
  static Uint8List _withHoldBack(Uint8List playlist) => utf8.encode(
        utf8.decode(playlist).replaceFirst(
              '#EXTM3U',
              '#EXTM3U\n#EXT-X-SERVER-CONTROL:HOLD-BACK=$_holdBackSeconds.0',
            ),
      );

  Future<void> _serveFile(
    HttpRequest request,
    String name,
    ContentType contentType, {
    required String cacheControl,
  }) async {
    final dir = _dir;
    if (dir == null || _isClosed) {
      request.response
        ..statusCode = HttpStatus.serviceUnavailable
        ..close();
      return;
    }

    final file = File('${dir.path}/$name');
    Uint8List bytes;
    try {
      if (!await file.exists()) {
        request.response
          ..statusCode = HttpStatus.notFound
          ..close();
        return;
      }
      bytes = await file.readAsBytes();
      if (name == 'live.m3u8') bytes = _withHoldBack(bytes);
    } catch (_) {
      try {
        request.response
          ..statusCode = HttpStatus.notFound
          ..close();
      } catch (_) {}
      return;
    }

    try {
      _addCorsHeaders(request.response);
      request.response
        ..headers.contentType = contentType
        ..headers.set('Cache-Control', cacheControl)
        ..headers.contentLength = bytes.length
        ..add(bytes);
      await request.response.close();
    } catch (_) {
      // Receiver aborted the download — normal during channel switches.
    }
  }
}
