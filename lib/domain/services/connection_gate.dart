import 'dart:async';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/logger.dart';

final connectionGateProvider =
    Provider<ConnectionGate>((_) => ConnectionGate.instance);

/// Holds a channel back until the provider has a connection to spare.
///
/// Accounts allow a few connections at a time, and one that was closed still
/// counts for some seconds. Opening the next channel too early makes some
/// providers send a video that says "connection limit reached". It plays like
/// any other channel, so nothing would ever reconnect.
///
/// That video can be told apart before it is shown: providers that do this send
/// viewers of a real channel on to another server, and answer with the video
/// themselves.
class ConnectionGate {
  @visibleForTesting
  ConnectionGate({
    this.patience = const Duration(seconds: 10),
    this.interval = const Duration(milliseconds: 700),
    this.settle = const Duration(seconds: 2),
    this.timeout = const Duration(seconds: 4),
  });

  static final instance = ConnectionGate();

  /// How long to wait for a connection. After that the channel is opened anyway:
  /// the video says which devices are in the way.
  final Duration patience;

  /// The time between two questions.
  final Duration interval;

  /// How long a connection may still count that was only opened to ask.
  final Duration settle;

  /// How long an answer may take.
  final Duration timeout;

  /// Hosts that have sent a viewer on to another server.
  final _redirecting = <String>{};

  /// How often in a row a host has not done that. Most providers never do.
  final _direct = <String, int>{};
  static const _maxDirect = 3;

  /// Returns when [url] can be opened. The caller has to close what it has open
  /// itself before.
  ///
  /// [isCancelled] tells whether the channel is no longer wanted. [onBusy] is
  /// called once if there is no free connection.
  Future<void> wait(
    String url, {
    required bool Function() isCancelled,
    void Function()? onBusy,
  }) async {
    final uri = Uri.tryParse(url);
    if (uri == null || !(uri.isScheme('http') || uri.isScheme('https'))) return;
    // Loaded in pieces, without a lasting connection.
    if (uri.path.toLowerCase().endsWith('.m3u8')) return;

    final started = clock.now();
    var isBusy = false;
    while (!isCancelled()) {
      if ((_direct[uri.host] ?? 0) >= _maxDirect) return;

      final answer = await _ask(uri);
      if (isCancelled() || answer == _Answer.other) return;
      if (answer == _Answer.redirect) {
        learn(uri);
        return;
      }

      if (!_redirecting.contains(uri.host)) {
        // Probably the channel itself.
        _direct[uri.host] = (_direct[uri.host] ?? 0) + 1;
        await Future<void>.delayed(settle);
        return;
      }

      if (clock.now().difference(started) >= patience) {
        AppLogger.warning('No free connection after ${patience.inSeconds}s');
        return;
      }
      if (!isBusy) {
        AppLogger.info('All connections are in use. Waiting for a free one');
        isBusy = true;
        onBusy?.call();
      }
      await Future<void>.delayed(interval);
    }
  }

  /// Remember that the host of [url] sends viewers on to another server.
  void learn(Uri url) {
    _redirecting.add(url.host);
    _direct.remove(url.host);
  }

  /// Whether an answer that came from [url] itself cannot be a channel.
  bool isNotice(Uri url) => _redirecting.contains(url.host);

  Future<_Answer> _ask(Uri uri) async {
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final request = await client.getUrl(uri).timeout(timeout);
      request.followRedirects = false;
      request.headers.set(HttpHeaders.userAgentHeader, 'libmpv');
      final response = await request.close().timeout(timeout);
      if (response.isRedirect) return _Answer.redirect;
      return response.statusCode >= 200 && response.statusCode < 300
          ? _Answer.direct
          : _Answer.other;
    } catch (e) {
      // The player will run into the same, and knows what to do about it.
      return _Answer.other;
    } finally {
      // Drops the connection. Nothing of the stream is read.
      client.close(force: true);
    }
  }
}

enum _Answer {
  /// Sent on to another server: there is a free connection.
  redirect,

  /// A stream from the provider itself.
  direct,

  /// An error, or nothing at all.
  other,
}
