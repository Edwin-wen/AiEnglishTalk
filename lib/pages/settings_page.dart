import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models/server_profile.dart';
import '../providers/app_state.dart';
import '../providers/chat_state.dart';
import '../services/api_client.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  static const _targetLanguages = <String, String>{
    'zh-CN': '简体中文',
    'en': 'English',
    'ja': '日本語',
    'ko': '한국어',
  };

  static const _ttsVoices = <String, String>{
    'af_heart': 'af_heart（美式女声）',
    'af_bella': 'af_bella（美式女声）',
    'am_adam': 'am_adam（美式男声）',
    'bf_emma': 'bf_emma（英式女声）',
    'bm_george': 'bm_george（英式男声）',
  };

  bool _isSwitching = false;

  Future<void> _showProfileEditor({ServerProfile? existing}) async {
    final nameCtrl = TextEditingController(text: existing?.name ?? '本地大模型服务');
    final hostCtrl = TextEditingController(text: existing?.host ?? '');
    final portCtrl = TextEditingController(
      text: (existing?.port ?? 8090).toString(),
    );
    final keyCtrl = TextEditingController(text: existing?.apiKey ?? '');
    final formKey = GlobalKey<FormState>();
    var activateNow = true;
    var obscure = true;
    String? dialogError;
    var saving = false;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(existing == null ? '新增服务端' : '编辑服务端'),
          content: SingleChildScrollView(
            child: Form(
              key: formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextFormField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                      labelText: '服务备注名',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: hostCtrl,
                    decoration: const InputDecoration(
                      labelText: 'IP / IPv6 / HTTPS 地址',
                      hintText: '192.168.31.22 或 https://xxx.trycloudflare.com',
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (value) {
                      final isHttps = ApiClient.isHttpsInput(value);
                      final currentPort = portCtrl.text.trim();
                      if (isHttps && currentPort == '8090') {
                        portCtrl.text = '443';
                      } else if (!isHttps && currentPort == '443') {
                        portCtrl.text = '8090';
                      }
                    },
                    validator: (v) =>
                        (v == null || v.trim().isEmpty) ? '请输入地址' : null,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: portCtrl,
                    decoration: const InputDecoration(
                      labelText: '端口（HTTPS 可留空默认 443）',
                      border: OutlineInputBorder(),
                    ),
                    keyboardType: TextInputType.number,
                    validator: (v) => ApiClient.validatePort(hostCtrl.text, v),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: keyCtrl,
                    obscureText: obscure,
                    decoration: InputDecoration(
                      labelText: '访问密钥（API Key）',
                      border: const OutlineInputBorder(),
                      suffixIcon: IconButton(
                        icon: Icon(
                          obscure
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                        ),
                        onPressed: () =>
                            setDialogState(() => obscure = !obscure),
                      ),
                    ),
                    validator: (v) =>
                        (v == null || v.trim().isEmpty) ? '请输入密钥' : null,
                  ),
                  const SizedBox(height: 8),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: activateNow,
                    onChanged: (v) =>
                        setDialogState(() => activateNow = v ?? true),
                    title: const Text('保存并立即验证切换'),
                  ),
                  if (dialogError != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        dialogError!,
                        style: TextStyle(
                          color: Theme.of(ctx).colorScheme.error,
                          fontSize: 13,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: saving
                  ? null
                  : () async {
                      if (!formKey.currentState!.validate()) return;
                      setDialogState(() {
                        saving = true;
                        dialogError = null;
                      });
                      try {
                        await context.read<AppState>().saveOrUpdateProfile(
                              id: existing?.id,
                              name: nameCtrl.text,
                              host: hostCtrl.text,
                              port: ApiClient.resolvePort(
                                hostCtrl.text,
                                portCtrl.text,
                              ),
                              apiKey: keyCtrl.text,
                              activate: activateNow,
                            );
                        if (ctx.mounted) Navigator.pop(ctx);
                      } on ApiException catch (e) {
                        setDialogState(() {
                          saving = false;
                          dialogError = e.message;
                        });
                      } catch (e) {
                        setDialogState(() {
                          saving = false;
                          dialogError = '保存失败：$e';
                        });
                      }
                    },
              child: Text(saving ? '验证中...' : '保存'),
            ),
          ],
        ),
      ),
    );

    nameCtrl.dispose();
    hostCtrl.dispose();
    portCtrl.dispose();
    keyCtrl.dispose();
  }

  Future<void> _switchToProfile(ServerProfile profile) async {
    setState(() => _isSwitching = true);
    try {
      await context.read<AppState>().switchProfile(profile);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已切换到：${profile.name}')),
        );
      }
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('切换失败：${e.message}')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('切换失败：$e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isSwitching = false);
    }
  }

  Future<void> _editSystemPrompt(AppState appState) async {
    final ctrl = TextEditingController(text: appState.settings.systemPrompt);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('系统提示词（System Prompt）'),
        content: TextField(
          controller: ctrl,
          maxLines: 5,
          decoration: const InputDecoration(
            hintText: '留空则使用服务端默认英文陪练提示词',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (result != null) {
      await appState.updateSettings(
        appState.settings.copyWith(systemPrompt: result.trim()),
      );
    }
  }

  Future<void> _confirmClearHistory() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('清空所有会话记录'),
        content: const Text('确定删除本地全部对话与翻译缓存吗？此操作不可恢复。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await context.read<ChatState>().clearAllConversations();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('已清空本地对话记录')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final appState = context.watch<AppState>();
    final profiles = appState.profiles;
    final activeId = appState.activeProfile?.id;
    final settings = appState.settings;
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('个人配置'),
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  '本地大模型服务',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                TextButton.icon(
                  onPressed: _isSwitching ? null : () => _showProfileEditor(),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('添加服务'),
                ),
              ],
            ),
          ),
          ...profiles.map((p) {
            final isActive = p.id == activeId;
            return Card(
              margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: ListTile(
                leading: Icon(
                  isActive
                      ? Icons.radio_button_checked
                      : Icons.radio_button_off,
                  color: isActive ? theme.colorScheme.primary : null,
                ),
                title: Row(
                  children: [
                    Flexible(
                      child: Text(
                        p.name,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (isActive) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.primaryContainer,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          '当前连接',
                          style: TextStyle(
                            fontSize: 11,
                            color: theme.colorScheme.onPrimaryContainer,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                subtitle: Text(p.displayAddress),
                onTap: (isActive || _isSwitching)
                    ? null
                    : () => _switchToProfile(p),
                trailing: PopupMenuButton<String>(
                  onSelected: (v) {
                    if (v == 'edit') {
                      _showProfileEditor(existing: p);
                    } else if (v == 'delete') {
                      appState.deleteProfile(p.id);
                    }
                  },
                  itemBuilder: (ctx) => [
                    const PopupMenuItem(value: 'edit', child: Text('编辑')),
                    if (profiles.length > 1)
                      const PopupMenuItem(value: 'delete', child: Text('删除')),
                  ],
                ),
              ),
            );
          }),
          const Divider(height: 28),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Text(
              '常规配置',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          SwitchListTile(
            title: const Text('默认使用语音输入模式'),
            subtitle: const Text('进入主页或新建页面默认展示语音输入按钮'),
            value: settings.defaultVoiceMode,
            onChanged: (v) => appState.updateSettings(
              settings.copyWith(defaultVoiceMode: v),
            ),
          ),
          SwitchListTile(
            title: const Text('自动播放 AI 语音回复'),
            subtitle: const Text('收到语音回复后立即自动播报'),
            value: settings.autoPlayReply,
            onChanged: (v) => appState.updateSettings(
              settings.copyWith(autoPlayReply: v),
            ),
          ),
          ListTile(
            title: const Text('语音翻译目标语言'),
            subtitle: Text(
              _targetLanguages[settings.translateTargetLang] ??
                  settings.translateTargetLang,
            ),
            trailing: DropdownButton<String>(
              value: _targetLanguages.containsKey(settings.translateTargetLang)
                  ? settings.translateTargetLang
                  : 'zh-CN',
              underline: const SizedBox.shrink(),
              items: _targetLanguages.entries
                  .map(
                    (e) => DropdownMenuItem(value: e.key, child: Text(e.value)),
                  )
                  .toList(),
              onChanged: (v) {
                if (v != null) {
                  appState.updateSettings(
                    settings.copyWith(translateTargetLang: v),
                  );
                }
              },
            ),
          ),
          ListTile(
            title: const Text('TTS 语音音色'),
            subtitle: Text(_ttsVoices[settings.ttsVoice] ?? settings.ttsVoice),
            trailing: DropdownButton<String>(
              value: _ttsVoices.containsKey(settings.ttsVoice)
                  ? settings.ttsVoice
                  : 'af_heart',
              underline: const SizedBox.shrink(),
              items: _ttsVoices.entries
                  .map(
                    (e) => DropdownMenuItem(value: e.key, child: Text(e.value)),
                  )
                  .toList(),
              onChanged: (v) {
                if (v != null) {
                  appState.updateSettings(settings.copyWith(ttsVoice: v));
                }
              },
            ),
          ),
          ListTile(
            title: Text('TTS 语速：${settings.ttsSpeed.toStringAsFixed(1)}x'),
            subtitle: Slider(
              value: settings.ttsSpeed,
              min: 0.7,
              max: 1.5,
              divisions: 8,
              label: '${settings.ttsSpeed.toStringAsFixed(1)}x',
              onChanged: (v) => appState.updateSettings(
                settings.copyWith(ttsSpeed: v),
              ),
            ),
          ),
          ListTile(
            title: const Text('系统提示词（System Prompt）'),
            subtitle: Text(
              settings.systemPrompt.isEmpty ? '使用服务端默认设定' : settings.systemPrompt,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _editSystemPrompt(appState),
          ),
          const Divider(height: 28),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                OutlinedButton.icon(
                  onPressed: _confirmClearHistory,
                  icon: const Icon(Icons.delete_sweep_outlined),
                  label: const Text('清空本地会话记录'),
                ),
                const SizedBox(height: 10),
                FilledButton.tonalIcon(
                  onPressed: () async {
                    Navigator.of(context).popUntil((r) => r.isFirst);
                    await appState.logout();
                  },
                  icon: const Icon(Icons.logout),
                  label: const Text('退出登录 / 切换认证'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
