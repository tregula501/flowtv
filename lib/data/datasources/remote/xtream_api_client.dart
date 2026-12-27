import 'package:dio/dio.dart';

import '../../../core/errors/exceptions.dart';
import '../../../core/utils/logger.dart';
import '../../../core/utils/retry.dart';

/// Xtream Codes API response models
class XtreamUserInfo {
  final String username;
  final String password;
  final String status;
  final String expDate;
  final bool isTrial;
  final int activeCons;
  final int maxConnections;
  final List<String> allowedFormats;

  XtreamUserInfo({
    required this.username,
    required this.password,
    required this.status,
    required this.expDate,
    required this.isTrial,
    required this.activeCons,
    required this.maxConnections,
    required this.allowedFormats,
  });

  factory XtreamUserInfo.fromJson(Map<String, dynamic> json) {
    return XtreamUserInfo(
      username: '${json['username'] ?? ''}',
      password: '${json['password'] ?? ''}',
      status: '${json['status'] ?? ''}',
      expDate: '${json['exp_date'] ?? ''}',
      isTrial: json['is_trial'] == '1',
      activeCons: int.tryParse(json['active_cons']?.toString() ?? '0') ?? 0,
      maxConnections: int.tryParse(json['max_connections']?.toString() ?? '1') ?? 1,
      allowedFormats: (json['allowed_output_formats'] as List?)
              ?.map((e) => e.toString())
              .toList() ??
          [],
    );
  }
}

class XtreamCategory {
  final String id;
  final String name;
  final int? parentId;

  XtreamCategory({
    required this.id,
    required this.name,
    this.parentId,
  });

  factory XtreamCategory.fromJson(Map<String, dynamic> json) {
    return XtreamCategory(
      id: json['category_id']?.toString() ?? '',
      name: json['category_name'] ?? '',
      parentId: int.tryParse(json['parent_id']?.toString() ?? ''),
    );
  }
}

class XtreamChannel {
  final int id;
  final String name;
  final String streamIcon;
  final String epgChannelId;
  final String categoryId;
  final int? channelNumber;

  XtreamChannel({
    required this.id,
    required this.name,
    required this.streamIcon,
    required this.epgChannelId,
    required this.categoryId,
    this.channelNumber,
  });

  factory XtreamChannel.fromJson(Map<String, dynamic> json) {
    return XtreamChannel(
      id: int.tryParse(json['stream_id']?.toString() ?? '0') ?? 0,
      name: json['name'] ?? '',
      streamIcon: json['stream_icon'] ?? '',
      epgChannelId: json['epg_channel_id'] ?? '',
      categoryId: json['category_id']?.toString() ?? '',
      channelNumber: int.tryParse(json['num']?.toString() ?? ''),
    );
  }
}

class XtreamVodItem {
  final int id;
  final String name;
  final String streamIcon;
  final String categoryId;
  final String? plot;
  final String? cast;
  final String? director;
  final String? genre;
  final String? releaseDate;
  final double? rating;

  XtreamVodItem({
    required this.id,
    required this.name,
    required this.streamIcon,
    required this.categoryId,
    this.plot,
    this.cast,
    this.director,
    this.genre,
    this.releaseDate,
    this.rating,
  });

  factory XtreamVodItem.fromJson(Map<String, dynamic> json) {
    return XtreamVodItem(
      id: int.tryParse(json['stream_id']?.toString() ?? '0') ?? 0,
      name: json['name'] ?? '',
      streamIcon: json['stream_icon'] ?? '',
      categoryId: json['category_id']?.toString() ?? '',
      plot: json['plot'],
      cast: json['cast'],
      director: json['director'],
      genre: json['genre'],
      releaseDate: json['releaseDate'],
      rating: double.tryParse(json['rating']?.toString() ?? ''),
    );
  }
}

class XtreamSeries {
  final int id;
  final String name;
  final String cover;
  final String categoryId;
  final String? plot;
  final String? cast;
  final String? director;
  final String? genre;
  final double? rating;

  XtreamSeries({
    required this.id,
    required this.name,
    required this.cover,
    required this.categoryId,
    this.plot,
    this.cast,
    this.director,
    this.genre,
    this.rating,
  });

  factory XtreamSeries.fromJson(Map<String, dynamic> json) {
    return XtreamSeries(
      id: int.tryParse(json['series_id']?.toString() ?? '0') ?? 0,
      name: json['name'] ?? '',
      cover: json['cover'] ?? '',
      categoryId: json['category_id']?.toString() ?? '',
      plot: json['plot'],
      cast: json['cast'],
      director: json['director'],
      genre: json['genre'],
      rating: double.tryParse(json['rating']?.toString() ?? ''),
    );
  }
}

/// Xtream Codes API client
class XtreamApiClient {
  final Dio _dio;
  final bool _ownsDio;
  final String serverUrl;
  final String username;
  final String password;

  XtreamApiClient({
    required this.serverUrl,
    required this.username,
    required this.password,
    Dio? dio,
  })  : _dio = dio ?? Dio(BaseOptions(
          connectTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(seconds: 30),
          sendTimeout: const Duration(seconds: 15),
        )),
        _ownsDio = dio == null;

  /// Close the internal Dio client if it was created by this client.
  void close() {
    if (_ownsDio) _dio.close();
  }

  String get _baseUrl {
    var url = serverUrl;
    if (!url.endsWith('/')) url += '/';
    return '${url}player_api.php';
  }

  Map<String, String> get _authParams => {
        'username': username,
        'password': password,
      };

  Future<Map<String, dynamic>> _request(
    String action, [
    Map<String, String>? extraParams,
  ]) async {
    return withRetry(
      () => _doRequest(action, extraParams),
      label: 'Xtream $action',
    );
  }

  Future<Map<String, dynamic>> _doRequest(
    String action, [
    Map<String, String>? extraParams,
  ]) async {
    try {
      final params = {
        ..._authParams,
        'action': action,
        ...?extraParams,
      };

      final response = await _dio.get<Map<String, dynamic>>(
        _baseUrl,
        queryParameters: params,
      );

      if (response.data == null) {
        throw const ApiException('Empty response from server');
      }

      return response.data!;
    } on DioException catch (e) {
      AppLogger.error('Xtream API error', e);
      throw ApiException(
        'API request failed: ${e.message}',
        statusCode: e.response?.statusCode,
        originalError: e,
      );
    }
  }

  /// Request that returns a List (for category/stream list endpoints)
  Future<List<dynamic>> _requestList(
    String action, [
    Map<String, String>? extraParams,
  ]) async {
    return withRetry(
      () => _doRequestList(action, extraParams),
      label: 'Xtream $action',
    );
  }

  Future<List<dynamic>> _doRequestList(
    String action, [
    Map<String, String>? extraParams,
  ]) async {
    try {
      final params = {
        ..._authParams,
        'action': action,
        ...?extraParams,
      };

      final response = await _dio.get<dynamic>(
        _baseUrl,
        queryParameters: params,
      );

      if (response.data == null) {
        throw const ApiException('Empty response from server');
      }

      if (response.data is List) {
        return response.data as List<dynamic>;
      }

      // PHP servers send a list as a map when its keys have gaps, and an empty
      // list as an empty map.
      final data = response.data;
      if (data is Map && data.keys.every((k) => int.tryParse('$k') != null)) {
        return data.values.toList();
      }

      // Anything else is an error report, not an empty list. Taking it for one
      // would delete every channel of the playlist.
      throw ApiException('$action returned an unexpected answer');
    } on DioException catch (e) {
      AppLogger.error('Xtream API error', e);
      throw ApiException(
        'API request failed: ${e.message}',
        statusCode: e.response?.statusCode,
        originalError: e,
      );
    }
  }

  /// Authenticate and get user info
  Future<XtreamUserInfo> authenticate() async {
    final response = await _request('get_user_info');

    final userInfo = response['user_info'];
    if (userInfo is! Map<String, dynamic>) {
      throw const ApiException('Authentication failed');
    }
    // Servers report a wrong or expired login with a normal answer.
    final status = '${userInfo['status'] ?? ''}';
    if (const {'0', 'false'}.contains('${userInfo['auth'] ?? 1}') ||
        const {'expired', 'banned', 'disabled'}
            .contains(status.toLowerCase())) {
      throw LoginException(
        'The provider rejected the login'
        '${status.isEmpty ? '' : ' (account status: $status)'}',
      );
    }

    return XtreamUserInfo.fromJson(userInfo);
  }

  /// Get live TV categories
  Future<List<XtreamCategory>> getLiveCategories() async {
    final response = await _requestList('get_live_categories');
    return response
        .whereType<Map<String, dynamic>>()
        .map((e) => XtreamCategory.fromJson(e))
        .toList();
  }

  /// Get live TV channels
  Future<List<XtreamChannel>> getLiveStreams([String? categoryId]) async {
    final params = categoryId != null ? {'category_id': categoryId} : null;
    final response = await _requestList('get_live_streams', params);
    return response
        .whereType<Map<String, dynamic>>()
        .map((e) => XtreamChannel.fromJson(e))
        .toList();
  }

  /// Get VOD categories
  Future<List<XtreamCategory>> getVodCategories() async {
    final response = await _requestList('get_vod_categories');
    return response
        .whereType<Map<String, dynamic>>()
        .map((e) => XtreamCategory.fromJson(e))
        .toList();
  }

  /// Get VOD streams
  Future<List<XtreamVodItem>> getVodStreams([String? categoryId]) async {
    final params = categoryId != null ? {'category_id': categoryId} : null;
    final response = await _requestList('get_vod_streams', params);
    return response
        .whereType<Map<String, dynamic>>()
        .map((e) => XtreamVodItem.fromJson(e))
        .toList();
  }

  /// Get series categories
  Future<List<XtreamCategory>> getSeriesCategories() async {
    final response = await _requestList('get_series_categories');
    return response
        .whereType<Map<String, dynamic>>()
        .map((e) => XtreamCategory.fromJson(e))
        .toList();
  }

  /// Get series list
  Future<List<XtreamSeries>> getSeries([String? categoryId]) async {
    final params = categoryId != null ? {'category_id': categoryId} : null;
    final response = await _requestList('get_series', params);
    return response
        .whereType<Map<String, dynamic>>()
        .map((e) => XtreamSeries.fromJson(e))
        .toList();
  }

  String get _login =>
      '${Uri.encodeComponent(username)}/${Uri.encodeComponent(password)}';

  /// Build stream URL for live TV.
  ///
  /// Note: Xtream Codes protocol requires credentials in the URL path.
  /// This is inherent to the API standard and cannot be avoided.
  /// The [AppLogger] redacts credentials from logged URLs automatically.
  /// They are encoded: a `/`, `?` or `#` in a password would break the address.
  String getLiveStreamUrl(int streamId, {String format = 'm3u8'}) {
    var url = serverUrl;
    if (!url.endsWith('/')) url += '/';
    return '${url}live/$_login/$streamId.$format';
  }

  /// Build stream URL for VOD.
  /// See [getLiveStreamUrl] for credential handling notes.
  String getVodStreamUrl(int streamId, {String format = 'm3u8'}) {
    var url = serverUrl;
    if (!url.endsWith('/')) url += '/';
    return '${url}movie/$_login/$streamId.$format';
  }

  /// Build stream URL for series episode.
  /// See [getLiveStreamUrl] for credential handling notes.
  String getSeriesStreamUrl(int streamId, {String format = 'm3u8'}) {
    var url = serverUrl;
    if (!url.endsWith('/')) url += '/';
    return '${url}series/$_login/$streamId.$format';
  }
}
