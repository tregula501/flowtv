import 'dart:io';

/// Stands in for ffmpeg in the cast proxy tests. Runs as a real process: turns
/// every 1000 bytes from stdin into one HLS segment in the working directory,
/// quits when stdin closes, and crashes when it reads a `!`.
Future<void> main(List<String> args) async {
  final playlist = File('live.m3u8');
  final segments = <int>[];
  var next = 0;
  if (args.any((a) => a.contains('append_list')) && playlist.existsSync()) {
    segments.addAll(RegExp(r'seg_(\d+)')
        .allMatches(playlist.readAsStringSync())
        .map((m) => int.parse(m[1]!)));
    next = segments.last + 1;
  }

  var pending = 0;
  await for (final data in stdin) {
    if (data.contains(0x21)) exit(1);
    pending += data.length;
    while (pending >= 1000) {
      pending -= 1000;
      File('seg_$next.ts').writeAsStringSync('segment $next');
      segments.add(next++);
      if (segments.length > 5) segments.removeAt(0);
      File('tmp')
        ..writeAsStringSync(
            ['#EXTM3U', for (final s in segments) 'seg_$s.ts'].join('\n'))
        ..renameSync(playlist.path);
    }
  }
}
