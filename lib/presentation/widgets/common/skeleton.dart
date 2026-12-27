import 'dart:math';

import 'package:flutter/material.dart';
import 'package:shimmer/shimmer.dart';

import '../../../core/themes/flow_colors.dart';
import '../../../core/themes/motion.dart';

/// Shimmer skeleton primitives shared across loading states.
///
/// These replace bare `CircularProgressIndicator`s with placeholders shaped like
/// the real content, so startup/refresh feels instant. Pure presentation: they
/// render behind existing `isLoading` guards and never read playback state.
///
/// Under reduced-motion the shimmer sweep is suppressed (a static grey block is
/// shown) so the screen is calm for users who opt out of animation.

/// A single rounded placeholder block. Use as a building brick for skeletons.
class ShimmerBox extends StatelessWidget {
  const ShimmerBox({
    super.key,
    this.width,
    this.height,
    this.borderRadius = 8,
    this.margin,
  });

  final double? width;
  final double? height;
  final double borderRadius;
  final EdgeInsetsGeometry? margin;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      margin: margin,
      decoration: BoxDecoration(
        color: FlowColors.of(context).cardBorder,
        borderRadius: BorderRadius.circular(borderRadius),
      ),
    );
  }
}

/// Wraps a tree of [ShimmerBox]es in a themed shimmer sweep. When reduced-motion
/// is active it returns the children without the animated sweep.
class Skeleton extends StatelessWidget {
  const Skeleton({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (context.reduceMotion) return child;
    final colors = FlowColors.of(context);
    return Shimmer.fromColors(
      baseColor: colors.cardBorder,
      // Lighter in the dark theme, darker in the light one: a light sweep would
      // melt into the page there.
      highlightColor:
          Color.lerp(colors.cardBorder, colors.controlBorder, 0.6)!,
      period: const Duration(milliseconds: 1400),
      child: child,
    );
  }
}

/// How the tiles of the channel grid are laid out. They get higher when the user
/// has made texts larger, and much wider: start times must not be cut off.
SliverGridDelegate channelGridDelegate(BuildContext context) {
  final scaler = MediaQuery.textScalerOf(context);
  final enlargement = max(0, scaler.scale(14) / 14 - 1);
  // An event has a line for the league, two for the teams, two at the bottom.
  final lines = scaler.scale(12) + 2 * scaler.scale(15) + 2 * scaler.scale(14);
  return SliverGridDelegateWithMaxCrossAxisExtent(
    maxCrossAxisExtent: 200 + 400.0 * enlargement,
    mainAxisExtent: 52 + lines * 1.35,
    crossAxisSpacing: 12,
    mainAxisSpacing: 12,
  );
}

/// A grid of channel-tile-shaped placeholders matching ChannelGrid's layout.
/// Drop in behind the channel-list loading guard.
class SkeletonChannelGrid extends StatelessWidget {
  const SkeletonChannelGrid({super.key, this.itemCount = 12});

  final int itemCount;

  @override
  Widget build(BuildContext context) {
    return Skeleton(
      child: GridView.builder(
        padding: const EdgeInsets.all(16),
        physics: const NeverScrollableScrollPhysics(),
        gridDelegate: channelGridDelegate(context),
        itemCount: itemCount,
        itemBuilder: (context, index) =>
            const ShimmerBox(borderRadius: 12),
      ),
    );
  }
}

/// A list of row-shaped placeholders (leading square + two text bars) matching
/// the mobile channel list / channel-picker layout.
class SkeletonList extends StatelessWidget {
  const SkeletonList({
    super.key,
    this.itemCount = 8,
    this.leadingSize = 48,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
  });

  final int itemCount;
  final double leadingSize;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return Skeleton(
      child: ListView.builder(
        padding: EdgeInsets.zero,
        physics: const NeverScrollableScrollPhysics(),
        itemCount: itemCount,
        itemBuilder: (context, index) => Padding(
          padding: padding,
          child: Row(
            children: [
              ShimmerBox(
                width: leadingSize,
                height: leadingSize,
                borderRadius: 8,
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    ShimmerBox(
                      width: double.infinity,
                      height: 12,
                      margin: EdgeInsets.only(right: 48),
                    ),
                    SizedBox(height: 8),
                    ShimmerBox(width: 120, height: 10),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A fade-in shimmer placeholder sized to fill its parent, for use as a
/// `CachedNetworkImage` placeholder so logos shimmer instead of popping in.
class ShimmerLogoPlaceholder extends StatelessWidget {
  const ShimmerLogoPlaceholder({super.key, this.borderRadius = 8});

  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    return Skeleton(
      child: ShimmerBox(borderRadius: borderRadius, width: double.infinity),
    );
  }
}
