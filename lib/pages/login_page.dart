import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models/server_profile.dart';
import '../providers/app_state.dart';
import '../services/api_client.dart';

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController(text: '本地大模型服务');
  final _hostCtrl = TextEditingController();
  final _portCtrl = TextEditingController(text: '8090');
  final _apiKeyCtrl = TextEditingController();

  bool _obscureKey = true;
  bool _isLoading = false;
  String? _errorText;
  String? _selectedProfileId;

  @override
  void initState() {
    super.initState();
    final appState = context.read<AppState>();
    final active = appState.activeProfile;
    if (active != null) {
      _fillFromProfile(active);
    }
    _errorText = appState.authNotice;
  }

  void _fillFromProfile(ServerProfile profile) {
    _selectedProfileId = profile.id;
    _nameCtrl.text = profile.name;
    _hostCtrl.text = profile.host;
    _portCtrl.text = profile.port.toString();
    _apiKeyCtrl.text = profile.apiKey;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _hostCtrl.dispose();
    _portCtrl.dispose();
    _apiKeyCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    final appState = context.read<AppState>();
    appState.clearAuthNotice();

    setState(() {
      _isLoading = true;
      _errorText = null;
    });

    try {
      final port = ApiClient.resolvePort(_hostCtrl.text, _portCtrl.text);
      await appState.loginAndSaveProfile(
        name: _nameCtrl.text,
        host: _hostCtrl.text,
        port: port,
        apiKey: _apiKeyCtrl.text,
        existingProfileId: _selectedProfileId,
      );
    } on ApiException catch (e) {
      if (mounted) {
        setState(() => _errorText = e.message);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _errorText = '连接失败：$e');
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final profiles = context.watch<AppState>().profiles;
    final theme = Theme.of(context);

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Icon(
                      Icons.graphic_eq_rounded,
                      size: 56,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'AiEnglishTalk',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '连接本地或 Colab 云端大模型服务（支持 IPv4 / IPv6 / HTTPS）',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 28),
                    if (profiles.isNotEmpty) ...[
                      DropdownButtonFormField<String>(
                        initialValue: _selectedProfileId,
                        decoration: const InputDecoration(
                          labelText: '快速选择已保存服务',
                          border: OutlineInputBorder(),
                          prefixIcon: Icon(Icons.history),
                        ),
                        items: profiles
                            .map(
                              (p) => DropdownMenuItem(
                                value: p.id,
                                child: Text(
                                  '${p.name} (${p.displayAddress})',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            )
                            .toList(),
                        onChanged: (id) {
                          if (id == null) return;
                          final found = profiles.firstWhere((p) => p.id == id);
                          setState(() => _fillFromProfile(found));
                        },
                      ),
                      const SizedBox(height: 16),
                    ],
                    TextFormField(
                      controller: _nameCtrl,
                      decoration: const InputDecoration(
                        labelText: '服务备注名（可选）',
                        border: OutlineInputBorder(),
                        prefixIcon: Icon(Icons.label_outline),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          flex: 7,
                          child: TextFormField(
                            controller: _hostCtrl,
                            decoration: const InputDecoration(
                              labelText: '服务端地址 / IP',
                              hintText: '192.168.31.22 或 https://xxx.trycloudflare.com',
                              border: OutlineInputBorder(),
                              prefixIcon: Icon(Icons.dns_outlined),
                            ),
                            keyboardType: TextInputType.url,
                            onChanged: (value) {
                              final isHttps = ApiClient.isHttpsInput(value);
                              final currentPort = _portCtrl.text.trim();
                              if (isHttps && currentPort == '8090') {
                                _portCtrl.text = '443';
                              } else if (!isHttps && currentPort == '443') {
                                _portCtrl.text = '8090';
                              }
                            },
                            validator: (v) {
                              if (v == null || v.trim().isEmpty) {
                                return '请输入 IP 地址或域名';
                              }
                              return null;
                            },
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          flex: 3,
                          child: TextFormField(
                            controller: _portCtrl,
                            decoration: const InputDecoration(
                              labelText: '端口',
                              hintText: '443/8090',
                              border: OutlineInputBorder(),
                            ),
                            keyboardType: TextInputType.number,
                            validator: (v) =>
                                ApiClient.validatePort(_hostCtrl.text, v),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: _apiKeyCtrl,
                      obscureText: _obscureKey,
                      decoration: InputDecoration(
                        labelText: '访问密钥（API Key）',
                        border: const OutlineInputBorder(),
                        prefixIcon: const Icon(Icons.vpn_key_outlined),
                        suffixIcon: IconButton(
                          icon: Icon(
                            _obscureKey
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                          ),
                          onPressed: () =>
                              setState(() => _obscureKey = !_obscureKey),
                        ),
                      ),
                      validator: (v) {
                        if (v == null || v.trim().isEmpty) {
                          return '请输入访问密钥';
                        }
                        return null;
                      },
                    ),
                    if (_errorText != null) ...[
                      const SizedBox(height: 16),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.errorContainer,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.error_outline,
                              color: theme.colorScheme.onErrorContainer,
                              size: 20,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _errorText!,
                                style: TextStyle(
                                  color: theme.colorScheme.onErrorContainer,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 24),
                    FilledButton.icon(
                      onPressed: _isLoading ? null : _submit,
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                      icon: _isLoading
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.link),
                      label: Text(_isLoading ? '正在连接并鉴权...' : '连接并登录'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
