import 'dart:io';

/// Stands in for ffmpeg in the cast proxy tests. Runs as a real process: turns
/// every 1000 bytes from stdin into one HLS segment in the working directory and
/// quits when stdin closes. A `!` makes it crash, a `?` makes it go on reading
/// without producing anything.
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
  var isStuck = false;
  await for (final data in stdin) {
    if (data.contains(0x21)) exit(1);
    if (data.contains(0x3f)) isStuck = true;
    if (isStuck) continue;
    pending += data.length;
    while (pending >= 1000) {
      pending -= 1000;
      File('seg_$next.ts').writeAsStringSync('segment $next');
      segments.add(next++);
      if (segments.length > 5) segments.removeAt(0);
      final temp = File('tmp')
        ..writeAsStringSync(
            ['#EXTM3U', for (final s in segments) 'seg_$s.ts'].join('\n'));
      _replace(temp, playlist);
    }
  }
}

/// Windows refuses to replace a file while somebody is reading it.
void _replace(File from, File to) {
  for (var attempt = 0;; attempt++) {
    try {
      from.renameSync(to.path);
      return;
    } on FileSystemException {
      if (attempt == 100) rethrow;
      sleep(const Duration(milliseconds: 5));
    }
  }
}
