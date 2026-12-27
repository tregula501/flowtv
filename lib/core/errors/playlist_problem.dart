import 'package:dio/dio.dart';

import 'exceptions.dart';

/// Why a playlist could not be loaded, as far as that helps the user.
enum PlaylistProblem {
  /// No connection, or no answer in time.
  noAnswer,

  /// The server says that it has a problem of its own.
  server,

  /// Something answers at the address, but not with a playlist: with a login
  /// page, for example, after the login in the address has expired.
  noList,

  /// The login of an Xtream account was not accepted.
  login,

  /// The app does not have the login of an Xtream account.
  noLogin,

  /// A list without channels.
  empty,

  tooLarge,

  other;

  factory PlaylistProblem.of(Object error) {
    if (error is! AppException) return other;
    if (error is LoginException) return login;
    if (error is MissingLoginException) return noLogin;
    if (error is EmptyPlaylistException) return empty;
    if (error is PlaylistTooLargeException) return tooLarge;

    final cause = error.originalError;
    if (cause is! DioException) {
      return error is PlaylistParseException || error is ApiException
          ? noList
          : other;
    }
    final status = cause.response?.statusCode;
    if (cause.type == DioExceptionType.badResponse && status != null) {
      if (status == 408 || status == 429 || status >= 500 && status < 600) {
        return server;
      }
      // Providers make up numbers of their own to say that an account is over.
      // An Xtream server gets the login with every request.
      return error is ApiException && status != 404 ? login : noList;
    }
    // An answer that is not what was asked for.
    final reason = cause.error;
    return reason is FormatException || reason is TypeError
        ? noList
        : noAnswer;
  }
}
