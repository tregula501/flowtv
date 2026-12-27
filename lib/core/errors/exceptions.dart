/// Base exception class for FlowTV
class AppException implements Exception {
  final String message;
  final String? code;
  final dynamic originalError;

  const AppException(this.message, {this.code, this.originalError});

  @override
  String toString() => 'AppException: $message${code != null ? ' (code: $code)' : ''}';
}

/// Exception for network-related errors
class NetworkException extends AppException {
  const NetworkException(super.message, {super.code, super.originalError});
}

/// Exception for playlist parsing errors
class PlaylistParseException extends AppException {
  const PlaylistParseException(super.message, {super.code, super.originalError});
}

/// Exception for EPG parsing errors
class EpgParseException extends AppException {
  const EpgParseException(super.message, {super.code, super.originalError});
}

/// Exception for file operations
class FileException extends AppException {
  const FileException(super.message, {super.code, super.originalError});
}

/// Exception for authentication/API errors
class ApiException extends AppException {
  final int? statusCode;

  const ApiException(
    super.message, {
    this.statusCode,
    super.code,
    super.originalError,
  });
}

/// The provider does not accept the login.
class LoginException extends ApiException {
  const LoginException(super.message);
}

/// The app does not have the login of an account (any more).
class MissingLoginException extends ApiException {
  const MissingLoginException(super.message);
}

/// More than this app can read.
class PlaylistTooLargeException extends PlaylistParseException {
  const PlaylistTooLargeException(super.message);
}

/// A playlist without channels.
class EmptyPlaylistException extends PlaylistParseException {
  const EmptyPlaylistException(super.message);
}
