import 'dart:async';
import 'dart:io';

import 'package:flowtv/domain/services/connection_gate.dart';
import 'package:flutter_test/flutter_test.dart';

/// Asks a real server that answers like the providers do.
void main() {
  late HttpServer server;
  late ConnectionGate gate;

  /// What the server answers next. The last one is repeated.
  late List<String> answers;
  late int asked;
  late int busy;

  /// Connections on which a stream is still being sent.
  late int streaming;

  setUp(() async {
    asked = busy = streaming = 0;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      asked++;
      final answer = answers.length > 1 ? answers.removeAt(0) : answers.first;
      final response = request.response;
      switch (answer) {
        case 'channel':
          await response.redirect(Uri.parse('http://127.0.0.1:1/stream'));
        case 'notice':
          // Sent without end, like a channel.
          final socket = await response.detachSocket(writeHeaders: false);
          var isOpen = true;
          streaming++;
          void hangUp() {
            if (isOpen) streaming--;
            isOpen = false;
            socket.destroy();
          }

          socket.listen((_) {}, onDone: hangUp, onError: (_) => hangUp());
          unawaited(socket.done.then((_) {}, onError: (_) {}));
          socket.write('HTTP/1.1 200 OK\r\nContent-Type: video/mp2t\r\n\r\n');
          while (isOpen) {
            socket.add(List.filled(1000, 71));
            await Future<void>.delayed(const Duration(milliseconds: 5));
          }
        case 'silent':
          break;
        default:
          response.statusCode = int.parse(answer);
          await response.close();
      }
    });
    gate = ConnectionGate(
      patience: const Duration(milliseconds: 600),
      interval: const Duration(milliseconds: 50),
      settle: const Duration(milliseconds: 200),
      timeout: const Duration(milliseconds: 500),
    );
  });

  tearDown(() => server.close(force: true));

  Future<Duration> wait({
    String path = '/7',
    bool Function()? isCancelled,
  }) async {
    final watch = Stopwatch()..start();
    await gate.wait(
      'http://127.0.0.1:${server.port}$path',
      isCancelled: isCancelled ?? () => false,
      onBusy: () => busy++,
    );
    return watch.elapsed;
  }

  test('lets a channel through at once when there is a free connection',
      () async {
    answers = ['channel'];
    expect(await wait(), lessThan(const Duration(milliseconds: 200)));
    expect(asked, 1);
    expect(busy, 0);
  });

  test('waits until the provider stops sending its notice', () async {
    answers = ['channel', 'notice', 'notice', 'notice', 'channel'];
    await wait();
    await wait();
    expect(asked, 5);
    expect(busy, 1, reason: 'reported once');
  });

  test('gives up after a while, to let the notice be seen', () async {
    answers = ['channel', 'notice'];
    await wait();
    final waited = await wait();
    expect(waited, greaterThan(const Duration(milliseconds: 600)));
    expect(waited, lessThan(const Duration(seconds: 2)));
  });

  test('does not keep connections of its own', () async {
    answers = ['channel', 'notice'];
    await wait();
    await wait();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(streaming, 0);
  });

  test('stops asking when the channel is not wanted any more', () async {
    answers = ['channel', 'notice'];
    await wait();
    var isCancelled = false;
    Timer(const Duration(milliseconds: 150), () => isCancelled = true);
    expect(await wait(isCancelled: () => isCancelled),
        lessThan(const Duration(milliseconds: 500)));
  });

  test('leaves providers alone that send the channel themselves', () async {
    answers = ['notice'];
    // The question may have counted as a connection. Let it pass.
    expect(await wait(), greaterThan(const Duration(milliseconds: 200)));
    for (var i = 0; i < 5; i++) {
      await wait();
    }
    expect(asked, 3);
    expect(busy, 0);
    expect(await wait(), lessThan(const Duration(milliseconds: 50)));
  });

  test('is not fooled by a notice at the first channel', () async {
    answers = ['notice', 'channel', 'notice', 'channel'];
    await wait(); // cannot know yet
    await wait();
    await wait();
    expect(asked, 4);
    expect(busy, 1);
  });

  test('leaves errors and silent servers to the player', () async {
    for (final answer in ['404', '403', '500', 'silent']) {
      answers = [answer];
      asked = 0;
      expect(await wait(), lessThan(const Duration(seconds: 1)),
          reason: answer);
      expect(asked, 1, reason: answer);
    }
  });

  test('asks only where it makes sense', () async {
    answers = ['channel'];
    await wait(path: '/live/7.m3u8');
    for (final url in ['rtsp://127.0.0.1/7', 'udp://239.0.0.1:1', '::', '']) {
      await gate.wait(url, isCancelled: () => false);
    }
    expect(asked, 0);
  });
}
