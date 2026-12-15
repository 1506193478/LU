import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:XL/request/config/api_endpoints.dart';
import 'package:XL/request/core/dio_factory.dart';
import 'package:XL/request/core/ech_adapter.dart';
import 'package:XL/request/core/network_error_mapper.dart';
import 'package:XL/services/network/bangumi_acceleration.dart';
import 'package:XL/services/storage/storage.dart';
import 'package:XL/utils/bangumi_mirror_credentials.dart';
import 'package:XL/utils/constants.dart';
import 'package:XL/utils/crypto.dart';

const String bangumiForceDirectExtra = 'bangumiForceDirect';

class BangumiClient {
  BangumiClient._();

  static final BangumiClient instance = BangumiClient._();

  Future<dynamic> get(
    String url, {
    Map<String, dynamic>? queryParameters,
    bool requiresAuth = false,
    String? accessToken,
    bool forceDirect = false,
    CancelToken? cancelToken,
  }) => _request(
    'GET',
    url,
    queryParameters: queryParameters,
    requiresAuth: requiresAuth,
    accessToken: accessToken,
    forceDirect: forceDirect,
    cancelToken: cancelToken,
  );

  Future<dynamic> post(
    String url, {
    Object? data,
    Map<String, dynamic>? queryParameters,
    bool requiresAuth = false,
    bool forceDirect = false,
    CancelToken? cancelToken,
  }) => _request(
    'POST',
    url,
    data: data,
    queryParameters: queryParameters,
    requiresAuth: requiresAuth,
    forceDirect: forceDirect,
    cancelToken: cancelToken,
  );

  Future<dynamic> _request(
    String method,
    String url, {
    Object? data,
    Map<String, dynamic>? queryParameters,
    required bool requiresAuth,
    String? accessToken,
    bool forceDirect = false,
    CancelToken? cancelToken,
  }) async {
    final uri = Uri.parse(url);
    final route = forceDirect
        ? BangumiAcceleration.direct
        : _route(uri, requiresAuth);
    try {
      final response = await DioFactory.bangumiDio.request(
        route == BangumiAcceleration.mirror
            ? ApiEndpoints.bangumiMirrorDomain +
                  uri.path +
                  (uri.hasQuery ? '?${uri.query}' : '')
            : url,
        data: data,
        queryParameters: queryParameters,
        options: Options(
          method: method,
          headers: _headers(
            route: route,
            requiresAuth: requiresAuth,
            accessToken: accessToken,
            method: method,
            path: uri.path,
            host: uri.host,
            data: data,
          ),
          extra: {
            if (route == BangumiAcceleration.ech) ...echExtra,
            if (forceDirect) bangumiForceDirectExtra: true,
          },
        ),
        cancelToken: cancelToken,
      );
      return response.data;
    } on DioException catch (e) {
      throw await NetworkErrorMapper.mapException(e);
    }
  }

  /// Requests carrying the access token only reach the official API over ECH.
  BangumiAcceleration _route(Uri uri, bool requiresAuth) {
    if (!ApiEndpoints.bangumiPublicApiHosts.contains(uri.host)) {
      return BangumiAcceleration.direct;
    }
    return requiresAuth ? BangumiAcceleration.ech : BangumiAcceleration.current;
  }

  Map<String, dynamic> _headers({
    required BangumiAcceleration route,
    required bool requiresAuth,
    String? accessToken,
    required String method,
    required String path,
    required String host,
    Object? data,
  }) {
    final headers = <String, dynamic>{...bangumiHTTPHeader};
    final token =
        (accessToken ??
                GStorage.getSetting<String>(SettingsKeys.bangumiAccessToken))
            .trim();
    // 官方 API 只在 ECH 上带 token；LU 的鉴权镜像域名本就是为带 token 设计的。
    if (requiresAuth &&
        (route == BangumiAcceleration.ech || host == 'api.bgmapi.com') &&
        token.isNotEmpty) {
      headers['Authorization'] = 'Bearer $token';
    }
    if (route == BangumiAcceleration.mirror &&
        _isProtectedMirrorPath(method, path)) {
      final timestamp = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final body = data == null ? '' : jsonEncode(data);
      headers['X-AppId'] = bangumiMirrorCredentials['id'];
      headers['X-Timestamp'] = timestamp;
      headers['X-Signature'] = generateBangumiMirrorSearchSignature(
        method: method,
        path: path,
        body: body,
        timestamp: timestamp,
      );
    }
    return headers;
  }

  bool _isProtectedMirrorPath(String method, String path) {
    if (method == 'POST' && path == '/v0/search/subjects') {
      return true;
    }
    if (method != 'GET') {
      return false;
    }
    return path.startsWith('/p1/subjects/') && path.endsWith('/comments') ||
        path.startsWith('/p1/episodes/') && path.endsWith('/comments') ||
        path.startsWith('/p1/characters/') && path.endsWith('/comments');
  }
}
