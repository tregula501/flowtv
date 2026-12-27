import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flowtv/domain/services/connection_gate.dart';
import 'package:flowtv/domain/services/hls_proxy_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// Runs the real proxy between a local "provider" and a real child process.
void main() {
  late Directory temp;
  late HttpServer provider;
  late HlsProxyService proxy;
  late List<Process> processes;
  late List<List<String>> launches;
  late Set<Process> running;
  late List<String> requests;
  late int failures;

  /// How the provider answers a path. Writes to the raw socket so that it can
  /// break off in ways an orderly HTTP server never would.
  late Map<String, Future<void> Function(Socket socket)> channels;

  /// Paths that lead to another address.
  late Map<String, String> redirects;

  const timing = HlsProxyTiming(
    ready: Duration(seconds: 4),
    answer: Duration(milliseconds: 1500),
    stall: Duration(milliseconds: 600),
    stuck: Duration(milliseconds: 800),
    stuckBytes: 4000,
    startSegments: 2,
    giveUp: Duration(seconds: 2),
    retry: Duration(milliseconds: 100),
  );

  // The Dart that belongs to the Flutter running this test.
  final cache = File(Platform.resolvedExecutable).parent.parent.parent.parent;
  final dart = '${cache.path}/dart-sdk/bin/dart';
  final fakeFfmpeg = File('test/helpers/fake_ffmpeg.dart').absolute.path;

  Future<void> sendChunk(Socket socket, String data) async {
    socket.write('${data.length.toRadixString(16)}\r\n$data\r\n');
    await socket.flush();
  }

  /// Sends for [duration], then leaves the connection to [ending].
  Future<void> Function(Socket) sends(
    Duration duration,
    FutureOr<void> Function(Socket socket) ending,
  ) =>
      (socket) async {
        final sw = Stopwatch()..start();
        while (sw.elapsed < duration) {
          await sendChunk(socket, 'x' * 500);
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        await ending(socket);
      };

  const forever = Duration(minutes: 1);

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('hls_proxy_test');
    processes = [];
    launches = [];
    running = {};
    requests = [];
    channels = {};
    redirects = {};
    failures = 0;

    provider = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    provider.listen((request) async {
      requests.add(request.uri.path);
      final channel = channels[request.uri.path];
      if (channel == null && !redirects.containsKey(request.uri.path)) {
        request.response.statusCode = 503;
        return request.response.close();
      }
      if (redirects[request.uri.path] case final target?) {
        return request.response.redirect(Uri.parse(target));
      }
      final socket = await request.response.detachSocket(writeHeaders: false);
      try {
        socket.write('HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n');
        await channel!(socket);
      } catch (_) {
        // The proxy hung up.
      } finally {
        socket.destroy();
      }
    });

    proxy = HlsProxyService.forTesting(
      tempDir: temp,
      gate: ConnectionGate(),
      timing: timing,
      launchFfmpeg: (args, workingDir) async {
        final process = await Process.start(dart, [fakeFfmpeg, ...args],
            workingDirectory: workingDir);
        processes.add(process);
        launches.add(args);
        running.add(process);
        unawaited(process.exitCode.then((_) => running.remove(process)));
        return process;
      },
    )..onFailed = () => failures++;
  });

  tearDown(() async {
    await proxy.stop();
    await provider.close(force: true);
    await Future.wait(processes.map((p) => p.exitCode));
    try {
      await temp.delete(recursive: true);
    } catch (_) {}
  });

  String url(String channel) => 'http://127.0.0.1:${provider.port}/$channel';

  Future<String?> get(String address) async {
    final client = HttpClient();
    try {
      final response = await (await client.getUrl(Uri.parse(address))).close();
      if (response.statusCode != 200) return null;
      return await response.transform(utf8.decoder).join();
    } on SocketException {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  Future<int> lastSegment(String address) async {
    final playlist = await get(address);
    return int.parse(RegExp(r'seg_(\d+)').allMatches(playlist!).last[1]!);
  }

  Future<void> until(bool Function() condition) async {
    final waited = Stopwatch()..start();
    while (!condition() && waited.elapsed < const Duration(seconds: 20)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  /// A server like the ones providers redirect to: it allows one connection and
  /// takes [answerAfter] to answer the first, second, ... request.
  Future<({String url, int Function() accepted, int Function() refused})>
      singleSlotServer(List<Duration> answerAfter) async {
    var accepted = 0;
    var refused = 0;
    var isBusy = false;
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    server.listen((socket) async {
      if (isBusy) {
        refused++;
        socket.write('HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\n\r\n');
        await socket.flush();
        return socket.destroy();
      }
      isBusy = true;
      final delay = answerAfter[accepted.clamp(0, answerAfter.length - 1)];
      accepted++;
      var isOpen = true;
      void hangUp() {
        if (isOpen) isBusy = false;
        isOpen = false;
        socket.destroy();
      }

      socket.listen((_) {}, onDone: hangUp, onError: (_) => hangUp());
      unawaited(socket.done.then((_) {}, onError: (_) {}));
      await Future<void>.delayed(delay);
      try {
        socket.write('HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n');
        while (isOpen) {
          await sendChunk(socket, 'x' * 500);
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      } catch (_) {
        // The proxy hung up.
      }
    });
    return (
      url: 'http://127.0.0.1:${server.port}/x',
      accepted: () => accepted,
      refused: () => refused,
    );
  }

  test('serves a playlist and its segments', () async {
    channels['/a'] = sends(forever, (_) {});
    final address = await proxy.start(url('a'));

    final playlist = await get(address!);
    final segment = RegExp(r'seg_\d+\.ts').firstMatch(playlist!)![0]!;
    expect(await get(address.replaceFirst('live.m3u8', segment)),
        startsWith('segment'));
    expect(await get(address.replaceFirst('live.m3u8', '../secret')), isNull);
  });

  test('one ffmpeg survives any number of broken connections', () async {
    // Cut off in the middle of a chunk, as a dropped connection is.
    channels['/a'] = sends(const Duration(milliseconds: 300), (socket) async {
      socket.write('ff\r\nxx');
      await socket.flush();
    });
    final address = await proxy.start(url('a'));
    final first = await lastSegment(address!);
    await Future<void>.delayed(const Duration(seconds: 4));

    expect(requests.length, greaterThan(5));
    expect(processes, hasLength(1));
    expect(await lastSegment(address), greaterThan(first + 5));
    expect(failures, 0);
  });

  test('replaces a connection that has gone silent', () async {
    channels['/a'] = sends(const Duration(milliseconds: 500),
        (_) => Future<void>.delayed(const Duration(seconds: 30)));
    final address = await proxy.start(url('a'));
    await Future<void>.delayed(const Duration(milliseconds: 2500));

    expect(requests.length, greaterThan(1));
    expect(processes, hasLength(1));
    expect(await get(address!), isNotNull);
  });

  test('waits longer for an answer than for the next data', () async {
    final server = await singleSlotServer([const Duration(milliseconds: 1000)]);
    redirects['/a'] = server.url;
    expect(await proxy.start(url('a')), isNotNull);
    expect(server.accepted(), 1);
  });

  test('closes the redirected connection too before opening another', () async {
    final server = await singleSlotServer(
        [const Duration(seconds: 30), const Duration(milliseconds: 50)]);
    redirects['/a'] = server.url;
    expect(await proxy.start(url('a')), isNotNull);
    expect(server.accepted(), 2);
    expect(server.refused(), 0);
  });

  test('keeps the connection limit notice off the TV', () async {
    final server = await singleSlotServer([const Duration(milliseconds: 50)]);
    redirects['/a'] = server.url;
    expect(await proxy.start(url('a')), isNotNull);

    // Another channel, while the provider still counts the one before.
    redirects.clear();
    channels['/b'] = sends(forever, (_) {});
    final b = proxy.start(url('b'));
    await Future<void>.delayed(const Duration(milliseconds: 1000));
    expect(processes, hasLength(2));
    expect(requests.where((r) => r == '/b').length, greaterThan(1));

    redirects['/b'] = server.url;
    channels.clear();
    expect(await b, isNotNull);
    expect(proxy.wasRefused, isFalse);
  });

  test('says so when all connections stay in use', () async {
    final server = await singleSlotServer([const Duration(milliseconds: 50)]);
    redirects['/a'] = server.url;
    await proxy.start(url('a'));
    redirects.clear();
    channels['/b'] = sends(forever, (_) {});
    expect(await proxy.start(url('b')), isNull);
    expect(proxy.wasRefused, isTrue);

    expect(await proxy.start(url('dead')), isNull);
    expect(proxy.wasRefused, isFalse, reason: 'that one is really dead');
  });

  test('deletes what killed casts have left behind, but not itself', () async {
    final old = Directory('${temp.path}/cast_hls/sOLD');
    await old.create(recursive: true);
    await File('${old.path}/seg_1.ts').writeAsString('x');

    channels['/a'] = sends(forever, (_) {});
    final address = await proxy.start(url('a'));
    expect(await old.exists(), isFalse);
    expect(await get(address!), isNotNull);
  });

  test('tells the receiver how far to stay behind', () async {
    channels['/a'] = sends(forever, (_) {});
    final playlist = await get((await proxy.start(url('a')))!);
    expect(playlist!.split('\n').take(2),
        ['#EXTM3U', '#EXT-X-SERVER-CONTROL:HOLD-BACK=10.0']);
  });

  test('waits until there is a reserve', () async {
    final patient = HlsProxyService.forTesting(
      tempDir: temp,
      gate: ConnectionGate(),
      timing: const HlsProxyTiming(startSegments: 4),
      launchFfmpeg: (args, workingDir) async {
        final process = await Process.start(dart, [fakeFfmpeg, ...args],
            workingDirectory: workingDir);
        processes.add(process);
        return process;
      },
    );
    channels['/a'] = sends(forever, (_) {});
    final playlist = await get((await patient.start(url('a')))!);
    expect(RegExp('seg_').allMatches(playlist!).length, greaterThan(3));
    await patient.stop();
  });

  test('starts ffmpeg again when it hangs at the start', () async {
    var isFirst = true;
    channels['/a'] = (socket) async {
      if (isFirst) await sendChunk(socket, '?');
      isFirst = false;
      await sends(forever, (_) {})(socket);
    };
    expect(await proxy.start(url('a')), isNotNull);
    expect(processes, hasLength(2));
    expect(running, hasLength(1));
  });

  test('starts ffmpeg again when it hangs in the middle', () async {
    var isFirst = true;
    channels['/a'] = sends(const Duration(milliseconds: 500), (socket) async {
      if (isFirst) await sendChunk(socket, '?');
      isFirst = false;
      await sends(forever, (_) {})(socket);
    });
    final address = await proxy.start(url('a'));
    final before = await lastSegment(address!);
    await until(() => processes.length > 1);
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    expect(await lastSegment(address), greaterThan(before + 3));
    expect(failures, 0);
  });

  test('gives up when no video ever comes out', () async {
    channels['/a'] = sends(const Duration(milliseconds: 500), (socket) async {
      await sendChunk(socket, '?');
      await sends(forever, (_) {})(socket);
    });
    expect(await proxy.start(url('a')), isNotNull);
    // Every ffmpeg gets stuck again.
    channels['/a'] = (socket) async {
      await sendChunk(socket, '?');
      await sends(forever, (_) {})(socket);
    };
    await until(() => failures > 0);
    expect(failures, 1);
    expect(proxy.isRunning, isFalse);
  });

  test('gives up and cleans up when the channel stays dead', () async {
    channels['/a'] = sends(const Duration(seconds: 1), (_) {});
    final address = await proxy.start(url('a'));
    channels.clear();
    await until(() => failures > 0 && running.isEmpty);

    expect(failures, 1);
    expect(proxy.isRunning, isFalse);
    expect(running, isEmpty);
    expect(await get(address!), isNull);
  });

  test('continues the segment numbers after a crash of ffmpeg', () async {
    var crash = true;
    channels['/a'] = sends(const Duration(seconds: 1), (socket) async {
      if (crash) await sendChunk(socket, '!');
      crash = false;
      await sends(forever, (_) {})(socket);
    });
    final address = await proxy.start(url('a'));
    var last = 0;
    await until(() => processes.length == 2);
    final beforeRestart = await lastSegment(address!);
    // The receiver must never see a number go back.
    while (last < beforeRestart + 20) {
      final segment = await lastSegment(address);
      expect(segment, greaterThanOrEqualTo(last));
      last = segment;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }

    expect(launches.map((args) => args.join(' ').contains('append_list')),
        [false, true]);
    expect(processes, hasLength(2));
    expect(failures, 0);
  });

  test('gives up when ffmpeg keeps crashing', () async {
    // 5 segments, then a crash. Never long enough for giving up on output.
    channels['/a'] = (socket) async {
      for (var i = 0; i < 10; i++) {
        await sendChunk(socket, 'x' * 500);
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
      await sendChunk(socket, '!');
      await Future<void>.delayed(const Duration(milliseconds: 100));
    };
    await proxy.start(url('a'));
    await until(() => failures > 0);

    expect(processes, hasLength(4));
    expect(failures, 1);
    expect(proxy.isRunning, isFalse);
  });

  test('a channel that never sends cannot be served', () async {
    expect(await proxy.start(url('dead')), isNull);
    expect(proxy.isRunning, isFalse);
    expect(failures, 0, reason: 'the caller already knows');
  });

  test('a new cast replaces one that is still starting', () async {
    channels['/b'] = sends(forever, (_) {});
    for (final delay in [0, 300, 1200, 3900]) {
      requests.clear();
      final a = proxy.start(url('dead'));
      await Future<void>.delayed(Duration(milliseconds: delay));
      final b = proxy.start(url('b'));

      final replaced = Stopwatch()..start();
      expect(await a, isNull, reason: 'after $delay ms');
      expect(replaced.elapsed, lessThan(const Duration(seconds: 1)),
          reason: 'it must not hold its connection until it gives up by itself');
      final address = await b;
      expect(address, isNotNull, reason: 'after $delay ms');

      requests.clear();
      await Future<void>.delayed(const Duration(milliseconds: 800));
      expect(requests, isNot(contains('/dead')), reason: 'after $delay ms');
      expect(running, hasLength(1), reason: 'after $delay ms');
      expect(await get(address!), isNotNull, reason: 'after $delay ms');
      await proxy.stop();
    }
  }, timeout: const Timeout(Duration(minutes: 1)));

  test('casting the same channel twice waits for the same stream', () async {
    channels['/a'] = sends(forever, (_) {});
    final both =
        await Future.wait([proxy.start(url('a')), proxy.start(url('a'))]);
    expect(both.first, isNotNull);
    expect(both.last, both.first);
    expect(processes, hasLength(1));
  });

  test('stopping leaves nothing behind', () async {
    channels['/a'] = sends(forever, (_) {});
    await proxy.start(url('a'));
    await proxy.stop();
    requests.clear();
    await Future<void>.delayed(const Duration(seconds: 1));

    expect(requests, isEmpty);
    expect(running, isEmpty);
    expect(failures, 0);
  });

  test('stopping while ffmpeg is being launched leaves nothing behind',
      () async {
    final launched = Completer<Process>();
    final slow = HlsProxyService.forTesting(
      tempDir: temp,
      gate: ConnectionGate(),
      timing: timing,
      launchFfmpeg: (args, workingDir) => launched.future,
    );
    final start = slow.start(url('a'));
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await slow.stop();
    final process = await Process.start(dart, [fakeFfmpeg]);
    processes.add(process);
    launched.complete(process);
    expect(await start, isNull);
    await process.exitCode.timeout(const Duration(seconds: 5));
  });

  test('stopping while starting leaves nothing behind', () async {
    channels['/a'] = sends(forever, (_) {});
    for (final delay in [0, 50, 200]) {
      final start = proxy.start(url('a'));
      await Future<void>.delayed(Duration(milliseconds: delay));
      await proxy.stop();
      expect(await start, isNull, reason: 'after $delay ms');
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(running, isEmpty, reason: 'after $delay ms');
      expect(proxy.isRunning, isFalse);
    }
  });
}
