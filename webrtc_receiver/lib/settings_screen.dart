import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class SettingsScreen extends StatefulWidget {
  final void Function(String ip, int port) onSaved;
  final bool isInitialSetup;
  final String? initialIp;
  final int? initialPort;

  const SettingsScreen({
    super.key,
    required this.onSaved,
    this.isInitialSetup = true,
    this.initialIp,
    this.initialPort,
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

enum _TestStatus { idle, testing, success, failed }

class _SettingsScreenState extends State<SettingsScreen> {
  final _formKey = GlobalKey<FormState>();
  final _ipCtrl = TextEditingController();
  final _portCtrl = TextEditingController();

  _TestStatus _testStatus = _TestStatus.idle;
  String _testMsg = '';

  @override
  void initState() {
    super.initState();
    _ipCtrl.text = widget.initialIp ?? '';
    _portCtrl.text = (widget.initialPort ?? 3000).toString();
  }

  @override
  void dispose() {
    _ipCtrl.dispose();
    _portCtrl.dispose();
    super.dispose();
  }

  // ── 测试连接 ──────────────────────────────────────────────────────────────

  Future<void> _testConnection() async {
    if (!_formKey.currentState!.validate()) return;
    FocusScope.of(context).unfocus();

    final ip = _ipCtrl.text.trim();
    final port = int.parse(_portCtrl.text.trim());

    setState(() {
      _testStatus = _TestStatus.testing;
      _testMsg = '正在测试连接...';
    });

    try {
      final res = await http
          .get(Uri.parse('http://$ip:$port/status'))
          .timeout(const Duration(seconds: 5));

      if (!mounted) return;
      if (res.statusCode == 200) {
        setState(() {
          _testStatus = _TestStatus.success;
          _testMsg = '连接成功！服务器运行正常 ✓';
        });
      } else {
        setState(() {
          _testStatus = _TestStatus.failed;
          _testMsg = '服务器响应异常 (HTTP ${res.statusCode})';
        });
      }
    } on TimeoutException {
      if (!mounted) return;
      setState(() {
        _testStatus = _TestStatus.failed;
        _testMsg = '连接超时，请检查 IP 地址和防火墙设置';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _testStatus = _TestStatus.failed;
        _testMsg = '无法连接到服务器，请确认 IP 正确且服务已启动';
      });
    }
  }

  // ── 保存并跳转 ─────────────────────────────────────────────────────────────

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    FocusScope.of(context).unfocus();

    final ip = _ipCtrl.text.trim();
    final port = int.parse(_portCtrl.text.trim());

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('server_ip', ip);
    await prefs.setInt('server_port', port);

    widget.onSaved(ip, port);

    if (mounted && !widget.isInitialSetup) {
      Navigator.pop(context);
    }
  }

  // ──────────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: widget.isInitialSetup
          ? null
          : AppBar(
              title: const Text('服务器设置'),
              backgroundColor: const Color(0xFF0f3460),
              centerTitle: true,
            ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 32),
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // ── Hero（仅首次启动） ─────────────────────────────────────
                if (widget.isInitialSetup) ...[
                  const SizedBox(height: 32),
                  const Center(
                    child: Icon(
                      Icons.videocam_rounded,
                      size: 80,
                      color: Color(0xFF00D4FF),
                    ),
                  ),
                  const SizedBox(height: 16),
                  const Center(
                    child: Text(
                      'CamView',
                      style: TextStyle(
                        fontSize: 34,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF00D4FF),
                        letterSpacing: 1,
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Center(
                    child: Text(
                      '实时摄像头查看器',
                      style:
                          TextStyle(color: Colors.white54, fontSize: 15),
                    ),
                  ),
                  const SizedBox(height: 44),
                ],

                // ── 提示卡片 ──────────────────────────────────────────────
                _InfoCard(
                  icon: Icons.info_outline_rounded,
                  text: '在 PC 上启动服务器后，终端会打印本机局域网 IP。'
                      '将该 IP 填入下方，手机需与 PC 连接同一 WiFi。',
                ),
                const SizedBox(height: 24),

                // ── 输入区 ───────────────────────────────────────────────
                const _SectionLabel('PC 服务器地址'),
                const SizedBox(height: 10),
                TextFormField(
                  controller: _ipCtrl,
                  decoration: const InputDecoration(
                    labelText: 'IP 地址',
                    hintText: '例如  192.168.1.100',
                    prefixIcon: Icon(Icons.computer_rounded),
                  ),
                  keyboardType: const TextInputType.numberWithOptions(
                      decimal: true),
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(
                        RegExp(r'[\d.]')),
                  ],
                  textInputAction: TextInputAction.next,
                  validator: (v) {
                    if (v == null || v.trim().isEmpty) {
                      return '请输入 IP 地址';
                    }
                    final parts = v.trim().split('.');
                    if (parts.length != 4 ||
                        parts.any((p) =>
                            int.tryParse(p) == null ||
                            int.parse(p) > 255)) {
                      return 'IP 格式不正确（例如 192.168.1.100）';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 14),
                TextFormField(
                  controller: _portCtrl,
                  decoration: const InputDecoration(
                    labelText: '端口',
                    hintText: '默认 3000',
                    prefixIcon: Icon(Icons.settings_ethernet_rounded),
                  ),
                  keyboardType: TextInputType.number,
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                  ],
                  textInputAction: TextInputAction.done,
                  validator: (v) {
                    if (v == null || v.isEmpty) return '请输入端口号';
                    final p = int.tryParse(v);
                    if (p == null || p < 1 || p > 65535) {
                      return '端口范围：1 ~ 65535';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 20),

                // ── 测试结果 ──────────────────────────────────────────────
                if (_testStatus != _TestStatus.idle)
                  _TestResultBanner(
                      status: _testStatus, message: _testMsg),
                if (_testStatus != _TestStatus.idle)
                  const SizedBox(height: 14),

                // ── 按钮区 ───────────────────────────────────────────────
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _testStatus == _TestStatus.testing
                            ? null
                            : _testConnection,
                        icon: _testStatus == _TestStatus.testing
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Color(0xFF00D4FF)),
                              )
                            : const Icon(Icons.wifi_find_rounded),
                        label: const Text('测试连接'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFF00D4FF),
                          side: const BorderSide(
                              color: Color(0xFF00D4FF)),
                          minimumSize: const Size(0, 52),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                ElevatedButton.icon(
                  onPressed: _save,
                  icon: const Icon(Icons.play_circle_filled_rounded),
                  label: Text(
                    widget.isInitialSetup ? '开始使用' : '保存并重连',
                  ),
                ),

                const SizedBox(height: 40),

                // ── 帮助 ─────────────────────────────────────────────────
                const _SectionLabel('如何找到 PC 的 IP 地址？'),
                const SizedBox(height: 12),
                _HelpStep(
                  number: '1',
                  text: 'Windows：按 Win + R，输入 cmd，按回车',
                ),
                _HelpStep(
                  number: '2',
                  text: '在命令行中输入  ipconfig  并回车',
                ),
                _HelpStep(
                  number: '3',
                  text: '找到"以太网"或"WLAN"下的 IPv4 地址',
                ),
                _HelpStep(
                  number: '4',
                  text: '将该 IP 填入上方输入框，点击"测试连接"验证',
                ),
                const SizedBox(height: 8),
                _InfoCard(
                  icon: Icons.warning_amber_rounded,
                  text: 'Windows 防火墙可能阻止连接。'
                      '如测试失败，请在防火墙入站规则中放行端口 3000（TCP）。',
                  color: Colors.orange,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Helper widgets
// ─────────────────────────────────────────────────────────────────────────────

class _SectionLabel extends StatelessWidget {
  final String text;
  const _SectionLabel(this.text);

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: const TextStyle(
        fontWeight: FontWeight.bold,
        fontSize: 15,
        color: Colors.white70,
      ),
    );
  }
}

class _InfoCard extends StatelessWidget {
  final IconData icon;
  final String text;
  final Color color;

  const _InfoCard({
    required this.icon,
    required this.text,
    this.color = const Color(0xFF00D4FF),
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF0f3460),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withOpacity(0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(
                  color: Colors.white70, fontSize: 13, height: 1.5),
            ),
          ),
        ],
      ),
    );
  }
}

class _TestResultBanner extends StatelessWidget {
  final _TestStatus status;
  final String message;
  const _TestResultBanner(
      {required this.status, required this.message});

  @override
  Widget build(BuildContext context) {
    final (bg, icon) = switch (status) {
      _TestStatus.success =>
        (const Color(0xFF1a4a2a), Icons.check_circle_rounded),
      _TestStatus.failed =>
        (const Color(0xFF4a1a1a), Icons.error_rounded),
      _TestStatus.testing =>
        (const Color(0xFF1a2a4a), Icons.hourglass_top_rounded),
      _TestStatus.idle => (Colors.transparent, Icons.info),
    };

    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Icon(icon, color: Colors.white70, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(
                  color: Colors.white, fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }
}

class _HelpStep extends StatelessWidget {
  final String number;
  final String text;
  const _HelpStep({required this.number, required this.text});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 24,
            height: 24,
            decoration: BoxDecoration(
              color: const Color(0xFF00D4FF).withOpacity(0.15),
              shape: BoxShape.circle,
            ),
            child: Center(
              child: Text(
                number,
                style: const TextStyle(
                  color: Color(0xFF00D4FF),
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(
                  color: Colors.white54, fontSize: 13, height: 1.5),
            ),
          ),
        ],
      ),
    );
  }
}
