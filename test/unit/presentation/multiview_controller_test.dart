import 'dart:async';

import 'package:flowtv/presentation/providers/multiview_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_player.dart';

/// Drives the real multi-view controller against fake native players.
void main() {
  late FakePlayers players;
  late ProviderContainer container;
  late MultiViewControllerNotifier controller;

  MultiViewState state() => container.read(multiViewControllerProvider);
  List<double> volumes() => players.created.map((p) => p.volume).toList();

  setUp(() {
    players = FakePlayers();
    container = ProviderContainer(overrides: [players.override]);
    controller = container.read(multiViewControllerProvider.notifier);
  });

  tearDown(() => container.dispose());

  test('only the active slot is audible when channels are added', () async {
    await controller.setChannelInSlot(0, testChannel(1));
    await controller.setChannelInSlot(1, testChannel(2));
    await controller.setChannelInSlot(2, testChannel(3));
    expect(volumes(), [100, 0, 0]);
  });

  test('a channel added to the active slot later is audible', () async {
    controller.setActiveAudioSlot(2);
    await controller.setChannelInSlot(0, testChannel(1));
    await controller.setChannelInSlot(2, testChannel(3));
    expect(volumes(), [0, 100]);
  });

  test('the volume is set before the stream opens', () async {
    await controller.setChannelInSlot(1, testChannel(2));
    expect(players.created.single.calls,
        ['volume 0', 'open http://example.test/2']);
  });

  test('replacing a removed channel keeps the slot muted', () async {
    await controller.setChannelInSlot(1, testChannel(1));
    await controller.clearSlot(1);
    await controller.setChannelInSlot(1, testChannel(2));
    expect(players.created.first.disposed, isTrue);
    expect(volumes().last, 0);
  });

  test('disabling releases every player and resets the audio slot', () async {
    for (var i = 0; i < maxMultiViewChannels; i++) {
      await controller.setChannelInSlot(i, testChannel(i));
    }
    controller.setActiveAudioSlot(3);
    await controller.disableMultiView();

    expect(players.created.every((p) => p.disposed), isTrue);
    expect(state().activeAudioSlot, 0);
    expect(state().slots.map((s) => s.isAudioActive),
        [true, false, false, false]);
    expect(state().slots.every((s) => s.player == null), isTrue);
  });

  test('slots work again after multi-view was closed', () async {
    await controller.setChannelInSlot(0, testChannel(1));
    final closing = controller.disableMultiView();
    await controller.setChannelInSlot(0, testChannel(2));
    await closing;

    expect(players.created.first.disposed, isTrue);
    expect(players.created.last.disposed, isFalse);
  });

  test('a harmless error does not stay on a tile that is playing', () async {
    players.alive.add(testChannel(1).streamUrl);
    await controller.setChannelInSlot(0, testChannel(1));
    final player = players.created.single..emitError('tcp: refused');
    expect(state().slots[0].error, isNotNull);
    await Future<void>.delayed(const Duration(milliseconds: 700));
    expect(state().slots[0].error, isNull, reason: 'it plays now');

    player.emitError('Error decoding audio.');
    expect(state().slots[0].error, isNull);
    player.drop();
    expect(state().slots[0].error, isNotNull);
  });

  test('leaving the app waits for players that are still closing', () async {
    players.disposeDelay = const Duration(milliseconds: 50);
    for (var i = 0; i < 3; i++) {
      await controller.setChannelInSlot(i, testChannel(i));
    }
    unawaited(controller.disableMultiView());
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await controller.disposeAllPlayers();
    expect(players.created, hasLength(3));
    expect(players.created.every((p) => p.disposed), isTrue);
  });

  test('disposing the provider releases every player', () async {
    await controller.setChannelInSlot(0, testChannel(1));
    await controller.setChannelInSlot(1, testChannel(2));
    container.dispose();
    await Future<void>.delayed(Duration.zero);
    expect(players.created.every((p) => p.disposed), isTrue);
  });
}
