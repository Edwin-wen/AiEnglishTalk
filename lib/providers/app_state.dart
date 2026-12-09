import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../models/server_profile.dart';
import '../services/api_client.dart';
import '../services/storage_service.dart';

class AppState extends ChangeNotifier {
  final StorageService _storage;
  final ApiClient _api;
  final Uuid _uuid = const Uuid();

  List<ServerProfile> _profiles = [];
  ServerProfile? _activeProfile;
  AppSettings _settings = const AppSettings();
  bool _isAuthenticated = false;
  bool _isInitializing = true;
  String? _authNotice;

  AppState(this._storage, this._api);

  List<ServerProfile> get profiles => List.unmodifiable(_profiles);
  ServerProfile? get activeProfile => _activeProfile;
  AppSettings get settings => _settings;
  bool get isAuthenticated => _isAuthenticated;
  bool get isInitializing => _isInitializing;
  String? get authNotice => _authNotice;

  Future<void> init() async {
    _isInitializing = true;
    notifyListeners();

    _profiles = _storage.loadProfiles();
    _settings = _storage.loadSettings();
    final activeId = _storage.loadActiveProfileId();

    if (activeId != null) {
      final idx = _profiles.indexWhere((p) => p.id == activeId);
      if (idx != -1) {
        _activeProfile = _profiles[idx];
      }
    }
    _activeProfile ??= _profiles.isNotEmpty ? _profiles.first : null;

    if (_activeProfile != null &&
        (_activeProfile!.accessToken?.isNotEmpty ?? false)) {
      try {
        await _api.verify(
          host: _activeProfile!.host,
          port: _activeProfile!.port,
          token: _activeProfile!.accessToken!,
        );
        _isAuthenticated = true;
      } on UnauthorizedException {
        if (_activeProfile!.apiKey.isNotEmpty) {
          try {
            final res = await _api.login(
              host: _activeProfile!.host,
              port: _activeProfile!.port,
              apiKey: _activeProfile!.apiKey,
            );
            await _updateProfileToken(_activeProfile!.id, res.accessToken);
            _isAuthenticated = true;
          } catch (_) {
            _isAuthenticated = false;
          }
        } else {
          _isAuthenticated = false;
        }
      } catch (_) {
        // Keep user on home if profile is saved locally or let them retry?
        // Per spec: if verify fails or unreachable at startup, allow entering login or retry.
        _isAuthenticated = false;
        _authNotice = '上次连接的服务暂时不可达，请检查网络或重新连接';
      }
    } else {
      _isAuthenticated = false;
    }

    _isInitializing = false;
    notifyListeners();
  }

  void clearAuthNotice() {
    if (_authNotice != null) {
      _authNotice = null;
      notifyListeners();
    }
  }

  Future<void> loginAndSaveProfile({
    required String name,
    required String host,
    required int port,
    required String apiKey,
    String? existingProfileId,
  }) async {
    final trimmedHost = host.trim();
    final trimmedName = name.trim().isEmpty ? '本地大模型服务' : name.trim();
    final trimmedKey = apiKey.trim();

    final loginRes = await _api.login(
      host: trimmedHost,
      port: port,
      apiKey: trimmedKey,
    );

    ServerProfile target;
    final matchIndex = existingProfileId != null
        ? _profiles.indexWhere((p) => p.id == existingProfileId)
        : _profiles.indexWhere(
            (p) => p.host == trimmedHost && p.port == port,
          );

    if (matchIndex != -1) {
      target = _profiles[matchIndex].copyWith(
        name: trimmedName,
        host: trimmedHost,
        port: port,
        apiKey: trimmedKey,
        accessToken: loginRes.accessToken,
      );
      _profiles[matchIndex] = target;
    } else {
      target = ServerProfile(
        id: _uuid.v4(),
        name: trimmedName,
        host: trimmedHost,
        port: port,
        apiKey: trimmedKey,
        accessToken: loginRes.accessToken,
      );
      _profiles.insert(0, target);
    }

    _activeProfile = target;
    _isAuthenticated = true;
    _authNotice = null;
    await _storage.saveProfiles(_profiles);
    await _storage.saveActiveProfileId(target.id);
    notifyListeners();
  }

  Future<void> switchProfile(ServerProfile profile, {String? overrideApiKey}) async {
    final apiKey = overrideApiKey ?? profile.apiKey;
    String? validToken = profile.accessToken;

    var verified = false;
    if (validToken != null && validToken.isNotEmpty) {
      try {
        await _api.verify(
          host: profile.host,
          port: profile.port,
          token: validToken,
        );
        verified = true;
      } on UnauthorizedException {
        verified = false;
      }
    }

    if (!verified) {
      if (apiKey.isEmpty) {
        throw const UnauthorizedException('该服务未保存密钥，请先编辑填写密钥');
      }
      final loginRes = await _api.login(
        host: profile.host,
        port: profile.port,
        apiKey: apiKey,
      );
      validToken = loginRes.accessToken;
    }

    final updated = profile.copyWith(
      apiKey: apiKey,
      accessToken: validToken,
    );
    final idx = _profiles.indexWhere((p) => p.id == profile.id);
    if (idx != -1) {
      _profiles[idx] = updated;
    }
    _activeProfile = updated;
    _isAuthenticated = true;
    await _storage.saveProfiles(_profiles);
    await _storage.saveActiveProfileId(updated.id);
    notifyListeners();
  }

  Future<void> saveOrUpdateProfile({
    String? id,
    required String name,
    required String host,
    required int port,
    required String apiKey,
    bool activate = false,
  }) async {
    if (activate) {
      await loginAndSaveProfile(
        name: name,
        host: host,
        port: port,
        apiKey: apiKey,
        existingProfileId: id,
      );
      return;
    }

    final trimmedName = name.trim().isEmpty ? '本地大模型服务' : name.trim();
    final trimmedHost = host.trim();
    final trimmedKey = apiKey.trim();

    if (id != null) {
      final idx = _profiles.indexWhere((p) => p.id == id);
      if (idx != -1) {
        final updated = _profiles[idx].copyWith(
          name: trimmedName,
          host: trimmedHost,
          port: port,
          apiKey: trimmedKey,
          clearToken: true,
        );
        _profiles[idx] = updated;
        if (_activeProfile?.id == id) {
          _activeProfile = updated;
        }
      }
    } else {
      _profiles.add(
        ServerProfile(
          id: _uuid.v4(),
          name: trimmedName,
          host: trimmedHost,
          port: port,
          apiKey: trimmedKey,
        ),
      );
    }

    await _storage.saveProfiles(_profiles);
    notifyListeners();
  }

  Future<void> deleteProfile(String id) async {
    if (_profiles.length <= 1) return;
    _profiles.removeWhere((p) => p.id == id);
    if (_activeProfile?.id == id) {
      _activeProfile = _profiles.first;
      await _storage.saveActiveProfileId(_activeProfile!.id);
    }
    await _storage.saveProfiles(_profiles);
    notifyListeners();
  }

  Future<void> handleUnauthorized([String? message]) async {
    if (_activeProfile != null) {
      await _updateProfileToken(_activeProfile!.id, null, clear: true);
    }
    _isAuthenticated = false;
    _authNotice = message ?? '登录状态已失效，请重新鉴权连接';
    notifyListeners();
  }

  Future<void> logout() async {
    await handleUnauthorized('已退出登录');
  }

  Future<void> updateSettings(AppSettings newSettings) async {
    _settings = newSettings;
    await _storage.saveSettings(newSettings);
    notifyListeners();
  }

  Future<void> _updateProfileToken(
    String id,
    String? token, {
    bool clear = false,
  }) async {
    final idx = _profiles.indexWhere((p) => p.id == id);
    if (idx != -1) {
      _profiles[idx] = _profiles[idx].copyWith(
        accessToken: token,
        clearToken: clear,
      );
      if (_activeProfile?.id == id) {
        _activeProfile = _profiles[idx];
      }
      await _storage.saveProfiles(_profiles);
    }
  }
}
