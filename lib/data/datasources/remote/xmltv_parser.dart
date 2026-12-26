import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:dio/dio.dart';
import 'package:xml/xml_events.dart';

import '../../../core/errors/exceptions.dart';
import '../../../core/utils/logger.dart';
import '../../../core/utils/retry.dart';

/// Temporary program data from XMLTV parsing
class XmltvProgram {
  final String channelId;
  final String title;
  final String? description;
  final DateTime startTime;
  final DateTime endTime;
  final String? category;
  final String? episode;
  final String? iconUrl;

  XmltvProgram({
    required this.channelId,
    required this.title,
    this.description,
    required this.startTime,
    required this.endTime,
    this.category,
    this.episode,
    this.iconUrl,
  });
}

/// Parsed EPG data from XMLTV
class XmltvParseResult {
  final List<XmltvProgram> programs;
  final int channelCount;
  final int programCount;

  XmltvParseResult({
    required this.programs,
    required this.channelCount,
    required this.programCount,
  });
}

/// Which programs of a guide are worth keeping.
typedef XmltvFilter = ({Set<String> channelIds, DateTime endsAfter});

/// XMLTV EPG parser
class XmltvParser {
  final Dio _dio;
  final bool _ownsDio;

  static final _tzSignRegex = RegExp(r'[+-]');

  XmltvParser({Dio? dio})
      : _dio = dio ?? Dio(),
        _ownsDio = dio == null;

  /// Close the internal Dio client if it was created by this parser.
  void close() {
    if (_ownsDio) _dio.close();
  }

  /// Parse XMLTV from URL with automatic retry on transient failures.
  ///
  /// Guides list thousands of channels and can exceed 100 MB, far more than a
  /// tablet can hold in memory. So the file is saved to [tempDir] first and then
  /// read piece by piece, keeping only what [keep] asks for. [keep] is called
  /// once the download is done.
  Future<XmltvParseResult> parseFromUrl(
    String url, {
    required Directory tempDir,
    Future<XmltvFilter> Function()? keep,
  }) async {
    return withRetry(
      () => _fetchAndParse(url, tempDir, keep),
      label: 'XMLTV fetch',
    );
  }

  Future<XmltvParseResult> _fetchAndParse(
    String url,
    Directory tempDir,
    Future<XmltvFilter> Function()? keep,
  ) async {
    // Always the same place, emptied first. If the app is closed during a
    // download, nobody else cleans up after it.
    final dir = Directory('${tempDir.path}/flowtv_epg');
    final file = File('${dir.path}/guide.xml');
    try {
      if (await dir.exists()) await dir.delete(recursive: true);
      await dir.create(recursive: true);

      AppLogger.info('Fetching EPG from: $url');

      await _dio.download(
        url,
        file.path,
        options: Options(receiveTimeout: const Duration(seconds: 120)),
      );

      if (await file.length() == 0) {
        throw const EpgParseException('Empty EPG data received');
      }

      return await parseFile(file, filter: await keep?.call());
    } on DioException catch (e) {
      AppLogger.error('Failed to fetch EPG', e);
      throw NetworkException(
        'Failed to download EPG: ${e.message}',
        originalError: e,
      );
    } finally {
      try {
        await dir.delete(recursive: true);
      } catch (e) {
        AppLogger.warning('Could not delete the downloaded EPG: $e');
      }
    }
  }

  static const _longestTag = 1 << 20;

  /// Keeps `&amp;` and the like from being split between two pieces of text.
  /// The XML decoder reads each piece on its own and would not recognize them.
  static final _keepEntitiesWhole = StreamTransformer<String, String>((input, cancelOnError) {
    var held = '';
    return input
        .transform(StreamTransformer<String, String>.fromHandlers(
          handleData: (data, sink) {
            final text = held + data;
            final start = text.lastIndexOf('&');
            final isOpen = start >= 0 &&
                text.length - start < 12 &&
                !text.contains(';', start);
            held = isOpen ? text.substring(start) : '';
            sink.add(isOpen ? text.substring(0, start) : text);
          },
          handleDone: (sink) {
            if (held.isNotEmpty) sink.add(held);
            sink.close();
          },
        ))
        .listen(null, cancelOnError: cancelOnError);
  });

  /// Parse a downloaded XMLTV file, gzipped or not, without loading it whole.
  Future<XmltvParseResult> parseFile(File file, {XmltvFilter? filter}) async {
    final head = await file.openRead(0, 2).expand((bytes) => bytes).toList();
    final isGzip = head.length == 2 && head[0] == 0x1f && head[1] == 0x8b;

    Stream<List<int>> bytes = file.openRead();
    if (isGzip) bytes = bytes.transform(gzip.decoder);

    final reader = _XmltvReader(filter);
    var unread = 0;
    try {
      await bytes
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(_keepEntitiesWhole)
          .map((text) {
            // The decoder waits for more when it cannot make sense of the text,
            // and starts over with every piece. No tag is anywhere near this
            // long, so there is nothing to wait for.
            unread += text.length;
            if (unread > _longestTag) {
              throw const EpgParseException('Invalid EPG: broken markup');
            }
            return text;
          })
          .toXmlEvents()
          .forEach((events) {
            if (events.isNotEmpty) unread = 0;
            events.forEach(reader.add);
          });
      return reader.finish();
    } on EpgParseException {
      rethrow;
    } catch (e) {
      throw EpgParseException('Failed to parse EPG: $e', originalError: e);
    }
  }

  /// Parse XMLTV content string (runs in isolate for large EPG files)
  Future<XmltvParseResult> parseContent(String content) async {
    return Isolate.run(() => _parseContentSync(content));
  }

  /// Synchronous parsing logic (runs in isolate).
  ///
  /// Uses event-based (pull) parsing via [parseEvents] to avoid building a
  /// full DOM tree in memory.
  static XmltvParseResult _parseContentSync(String content) {
    final reader = _XmltvReader(null);
    try {
      parseEvents(content).forEach(reader.add);
      return reader.finish();
    } on EpgParseException {
      rethrow;
    } catch (e) {
      throw EpgParseException('Failed to parse EPG: $e', originalError: e);
    }
  }

  /// Parse XMLTV date format (YYYYMMDDHHmmss +ZZZZ).
  /// Returns null if the date string is malformed so the caller can skip
  /// the program instead of inserting it with a wrong time.
  static DateTime? _parseXmltvDate(String dateStr) {
    try {
      final cleanDate = dateStr.replaceAll(' ', '');

      final year = int.parse(cleanDate.substring(0, 4));
      final month = int.parse(cleanDate.substring(4, 6));
      final day = int.parse(cleanDate.substring(6, 8));
      final hour = int.parse(cleanDate.substring(8, 10));
      final minute = int.parse(cleanDate.substring(10, 12));
      final second = cleanDate.length >= 14
          ? int.parse(cleanDate.substring(12, 14))
          : 0;

      // Handle timezone offset if present
      if (cleanDate.length > 14) {
        final tzStr = cleanDate.substring(14);
        final tzSign = tzStr.startsWith('-') ? -1 : 1;
        final tzOffset = tzStr.replaceAll(_tzSignRegex, '');
        final tzHours = int.parse(tzOffset.substring(0, 2));
        final tzMinutes = tzOffset.length >= 4
            ? int.parse(tzOffset.substring(2, 4))
            : 0;

        final utcTime = DateTime.utc(year, month, day, hour, minute, second);
        return utcTime.subtract(
          Duration(hours: tzSign * tzHours, minutes: tzSign * tzMinutes),
        );
      }

      return DateTime(year, month, day, hour, minute, second);
    } catch (_) {
      return null;
    }
  }
}

/// Collects programs from a stream of XML events.
class _XmltvReader {
  _XmltvReader(this._filter);

  final XmltvFilter? _filter;

  final _programs = <XmltvProgram>[];
  final _channelIds = <String>{};

  // Whether we have seen the root <tv> element.
  bool _foundTvRoot = false;

  // Inside a <programme> that the filter does not want.
  bool _isSkipping = false;

  // State while inside a <programme> element.
  bool _inProgramme = false;
  String? _channelId;
  String? _start;
  String? _stop;
  String? _title;
  String? _description;
  final List<String> _categories = [];
  String? _episode;
  String? _iconSrc;

  // The name of the direct child element we are currently reading text
  // from (e.g. "title", "desc", …).  Null when we are not inside a
  // relevant child element.
  String? _currentChild;

  // Nesting depth within a <programme>.  We need this to correctly
  // ignore nested elements inside children (e.g. <desc><b>bold</b></desc>)
  // and to know when the <programme> truly ends.
  int _programmeDepth = 0;

  bool _isWanted() {
    final filter = _filter;
    if (filter == null) return true;
    if (!filter.channelIds.contains(_channelId)) return false;
    final stop = _stop;
    final end = stop == null ? null : XmltvParser._parseXmltvDate(stop);
    return end != null && end.isAfter(filter.endsAfter);
  }

  void add(XmlEvent event) {
    if (_isSkipping) {
      if (event is XmlEndElementEvent && event.name == 'programme') {
        _isSkipping = false;
      }
      return;
    }

    if (event is XmlStartElementEvent) {
      if (event.name == 'tv') {
        _foundTvRoot = true;
      } else if (event.name == 'programme' && !_inProgramme) {
        _inProgramme = true;
        _programmeDepth = 1;

        // Extract attributes from the <programme> tag.
        _channelId = null;
        _start = null;
        _stop = null;
        _title = null;
        _description = null;
        _categories.clear();
        _episode = null;
        _iconSrc = null;
        _currentChild = null;

        for (final attr in event.attributes) {
          switch (attr.name) {
            case 'channel':
              _channelId = attr.value;
            case 'start':
              _start = attr.value;
            case 'stop':
              _stop = attr.value;
          }
        }

        if (!_isWanted()) {
          _inProgramme = false;
          _programmeDepth = 0;
          _isSkipping = !event.isSelfClosing;
          return;
        }

        // Self-closing <programme /> is technically valid XML but
        // useless – skip it.
        if (event.isSelfClosing) {
          _inProgramme = false;
          _programmeDepth = 0;
        }
      } else if (_inProgramme) {
        _programmeDepth++;

        // Only treat direct children (depth == 2) as data sources.
        if (_programmeDepth == 2) {
          switch (event.name) {
            // Some come more than once: a title in several languages, an
            // episode in several notations. Take the first.
            case 'title':
              _currentChild = _title == null ? event.name : null;
            case 'desc':
              _currentChild = _description == null ? event.name : null;
            case 'episode-num':
              final isReadable = event.attributes
                  .any((a) => a.name == 'system' && a.value == 'onscreen');
              if (isReadable) _episode = null;
              _currentChild = _episode == null ? event.name : null;
            case 'category':
              _categories.add('');
              _currentChild = event.name;
            case 'icon':
              // <icon> carries its data in the src attribute.
              for (final attr in event.attributes) {
                if (attr.name == 'src') {
                  _iconSrc = attr.value;
                  break;
                }
              }
              _currentChild = null;
            default:
              _currentChild = null;
          }
        }

        // Handle self-closing child tags (e.g. <icon src="…" />).
        if (event.isSelfClosing) {
          _programmeDepth--;
          if (_programmeDepth == 1) {
            _currentChild = null;
          }
        }
      }
    } else if (event is XmlTextEvent || event is XmlCDATAEvent) {
      if (_inProgramme && _currentChild != null) {
        final text = event is XmlCDATAEvent
            ? event.value
            : (event as XmlTextEvent).value;
        switch (_currentChild) {
          case 'title':
            _title = (_title ?? '') + text;
          case 'desc':
            _description = (_description ?? '') + text;
          case 'category':
            _categories.last += text;
          case 'episode-num':
            _episode = (_episode ?? '') + text;
        }
      }
    } else if (event is XmlEndElementEvent) {
      if (_inProgramme) {
        _programmeDepth--;

        if (event.name == 'programme' && _programmeDepth == 0) {
          // Finished a <programme> – build the result object.
          _inProgramme = false;
          _currentChild = null;

          final channelId = _channelId;
          final start = _start;
          final stop = _stop;
          if (channelId == null || start == null || stop == null) return;

          final startTime = XmltvParser._parseXmltvDate(start);
          final endTime = XmltvParser._parseXmltvDate(stop);
          if (startTime == null || endTime == null) return;

          _channelIds.add(channelId);

          _programs.add(XmltvProgram(
            channelId: channelId,
            title: _title ?? 'Unknown',
            startTime: startTime,
            endTime: endTime,
            description: _description,
            category: _categories.isEmpty ? null : _categories.join(', '),
            episode: _episode,
            iconUrl: _iconSrc,
          ));
        } else if (_programmeDepth == 1) {
          // Exiting a direct child element – _stop accumulating text.
          _currentChild = null;
        }
      }
    }

  }

  XmltvParseResult finish() {
    if (!_foundTvRoot) {
      throw const EpgParseException('Invalid EPG: missing <tv> root element');
    }
    return XmltvParseResult(
      programs: _programs,
      channelCount: _channelIds.length,
      programCount: _programs.length,
    );
  }
}
