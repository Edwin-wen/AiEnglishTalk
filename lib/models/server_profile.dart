class ServerProfile {
  final String id;
  final String name;
  final String host;
  final int port;
  final String apiKey;
  final String? accessToken;

  const ServerProfile({
    required this.id,
    required this.name,
    required this.host,
    this.port = 8090,
    required this.apiKey,
    this.accessToken,
  });

  ServerProfile copyWith({
    String? id,
    String? name,
    String? host,
    int? port,
    String? apiKey,
    String? accessToken,
    bool clearToken = false,
  }) {
    return ServerProfile(
      id: id ?? this.id,
      name: name ?? this.name,
      host: host ?? this.host,
      port: port ?? this.port,
      apiKey: apiKey ?? this.apiKey,
      accessToken: clearToken ? null : (accessToken ?? this.accessToken),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'host': host,
      'port': port,
      'apiKey': apiKey,
      'accessToken': accessToken,
    };
  }

  factory ServerProfile.fromJson(Map<String, dynamic> json) {
    return ServerProfile(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '本地大模型服务',
      host: json['host'] as String? ?? '',
      port: (json['port'] as num?)?.toInt() ?? 8090,
      apiKey: json['apiKey'] as String? ?? '',
      accessToken: json['accessToken'] as String?,
    );
  }

  String get displayAddress {
    final trimmed = host.trim();
    final lower = trimmed.toLowerCase();
    if (lower.startsWith('https://') && port == 443) {
      return trimmed.replaceFirst(RegExp(r'/+$'), '');
    }
    if (lower.startsWith('http://') && port == 80) {
      return trimmed.replaceFirst(RegExp(r'/+$'), '');
    }
    if (trimmed.contains(':') && !trimmed.startsWith('[') && !lower.contains('://')) {
      return '[$trimmed]:$port';
    }
    return '$trimmed:$port';
  }
}
