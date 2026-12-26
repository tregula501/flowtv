import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flowtv/domain/services/hls_proxy_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// Runs the real proxy between a local "provider" and a real child process.
void main() {
  late Directory temp;
  late HttpServer provider;
  late HlsProxyService proxy;
  late List<Process> processes;
  late Set<Process> running;
  late List<String> requests;
  late int failures;

  /// How the provider answers a path. Writes to the raw socket so that it can
  /// break off in ways an orderly HTTP server never would.
  late Map<String, Future<void> Function(Socket socket)> channels;

  const timing = HlsProxyTiming(
    ready: Duration(seconds: 4),
    stall: Duration(milliseconds: 600),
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
    running = {};
    requests = [];
    channels = {};
    failures = 0;

    provider = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    provider.listen((request) async {
      requests.add(request.uri.path);
      final channel = channels[request.uri.path];
      if (channel == null) {
        request.response.statusCode = 503;
        return request.response.close();
      }
      final socket = await request.response.detachSocket(writeHeaders: false);
      try {
        socket.write('HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n');
        await channel(socket);
      } catch (_) {
        // The proxy hung up.
      } finally {
        socket.destroy();
      }
    });

    proxy = HlsProxyService.forTesting(
      tempDir: temp,
      timing: timing,
      launchFfmpeg: (args, workingDir) async {
        final process = await Process.start(dart, [fakeFfmpeg, ...args],
            workingDirectory: workingDir);
        processes.add(process);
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

  test('gives up and cleans up when the channel stays dead', () async {
    channels['/a'] = sends(const Duration(seconds: 1), (_) {});
    final address = await proxy.start(url('a'));
    channels.clear();
    await Future<void>.delayed(const Duration(seconds: 5));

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
    final before = await lastSegment(address!);
    await Future<void>.delayed(const Duration(seconds: 3));

    expect(processes, hasLength(2));
    expect(await lastSegment(address), greaterThan(before));
    expect(failures, 0);
  });

  test('gives up when ffmpeg keeps crashing', () async {
    channels['/a'] = sends(const Duration(milliseconds: 700), (socket) async {
      await sendChunk(socket, '!');
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await proxy.start(url('a'));
    await Future<void>.delayed(const Duration(seconds: 9));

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

      expect(await a, isNull, reason: 'after $delay ms');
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
