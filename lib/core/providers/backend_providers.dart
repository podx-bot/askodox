import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/api_client.dart';
import '../auth/auth_controller.dart';
import '../auth/auth_models.dart';
import '../auth/auth_service.dart';
import '../auth/session_manager.dart';
import '../config/environment.dart';
import '../logging/app_logger.dart';
import '../persistence/local_store.dart';
import '../storage/file_storage.dart';
import '../sync/sync_models.dart';

final appConfigProvider = Provider<AppConfig>((ref) {
  final apiBaseUrl = const String.fromEnvironment('API_BASE_URL').trim();
  final explicitBackend = const String.fromEnvironment('BACKEND_PROVIDER').trim();

  final resolvedBackend = apiBaseUrl.isEmpty
      ? 'mock'
      : (explicitBackend.isNotEmpty ? explicitBackend : 'rest');

  return AppConfig.fromEnvironment({
    'APP_ENV': const String.fromEnvironment('APP_ENV', defaultValue: 'development'),
    'BACKEND_PROVIDER': resolvedBackend,
    'API_BASE_URL': apiBaseUrl,
    'STORAGE_URL': const String.fromEnvironment('STORAGE_URL'),
    'AUTH_OTP_ENABLED': const String.fromEnvironment('AUTH_OTP_ENABLED', defaultValue: 'false'),
    'MAPS_PROVIDER': const String.fromEnvironment('MAPS_PROVIDER', defaultValue: 'mock'),
    'LOGGING_LEVEL': const String.fromEnvironment('LOGGING_LEVEL', defaultValue: 'debug'),
  });
});

final localStoreProvider = Provider<LocalStore>((ref) => SharedPreferencesLocalStore());
final authenticationServiceProvider = Provider<AuthenticationService>((ref) => MockAuthenticationService());
final sessionManagerProvider = Provider<SessionManager>((ref) => SessionManager(
      ref.watch(localStoreProvider),
      ref.watch(authenticationServiceProvider),
    ));
final authSessionProvider = StateNotifierProvider<AuthController, AuthSession>(
  (ref) => AuthController(ref.watch(sessionManagerProvider)),
);

final apiClientProvider = Provider<ApiClient>((ref) {
  final config = ref.watch(appConfigProvider);
  return switch (config.backendProvider) {
    BackendProvider.mock => MockApiClient(),
    BackendProvider.rest => RestApiClient(baseUrl: config.apiBaseUrl!),
    _ => throw UnsupportedError('Backend provider ${config.backendProvider.name} is not wired to ApiClient yet.'),
  };
});

/// The API client with the signed-in person's token on every request (null token when signed out).
final askodoxSignedApiProvider = Provider<SignedApiClient>((ref) {
  final session = ref.watch(authSessionProvider);
  return SignedApiClient(ref.watch(apiClientProvider), session.user == null ? null : session.tokenPlaceholder);
});

final fileStorageProvider = Provider<FileStorage>((ref) => MockFileStorage());
final syncServiceProvider = Provider<SyncService>((ref) => MockSyncService());
final loggerProvider = Provider<AppLogger>((ref) => ConsoleAppLogger());
