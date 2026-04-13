import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

class PlayerScreen extends StatefulWidget {
  final String serverUrl; // ws://ip:port
  final VoidCallback onOpenSettings;

  const PlayerScreen({
    super.key,
    required this.serverUrl,
    required this.onOpenSettings,
  });

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  WebSocketChannel? _channel;
  StreamSubscription? _sub;

  RTCPeerConnection? _pc;
  final RTCVideoRenderer _renderer = RTCVideoRenderer();
  bool _rendererInitialized = false;

  bool _connected = false;
  bool _showControls = true;
  String _statusText = '连接中...';
  Timer? _controlsTimer;
  Timer? _reconnectTimer;

  // 显式指定类型，避免 flutter_webrtc 解析歧义
  static final Map<String, dynamic> _iceServers = {
    'iceServers': <Map<String, dynamic>>[
      {'urls': 'stun:stun.qq.com:3478'},
      {'urls': 'stun:stun.miwifi.com:3478'},
      {'urls': 'stun:stun.l.google.com:19302'},
      {'urls': 'stun:stun1.l.google.com:19302'},
    ],
  };

  @override
  void initState() {
    super.initState();
    _initRenderer();
    _scheduleHideControls();
  }

  Future<void> _initRenderer() async {
    debugPrint('[DEBUG] 开始初始化 RTCVideoRenderer');
    await _renderer.initialize();
    debugPrint('[DEBUG] RTCVideoRenderer 初始化完成');
    if (mounted) {
      setState(() => _rendererInitialized = true);
      _connectSignaling();
    }
  }

  @override
  void dispose() {
    _controlsTimer?.cancel();
    _reconnectTimer?.cancel();
    _sub?.cancel();
    // 同步先清 srcObject，防止 renderer dispose 时还持有 stream
    _renderer.srcObject = null;
    _renderer.dispose();
    // 异步关闭网络资源（不依赖 widget 状态，安全）
    _channel?.sink.close();
    _pc?.close();
    super.dispose();
  }

  // ── 重置信令与 PeerConnection（同步部分）────────────────────────────────────
  void _resetConnections() {
    _sub?.cancel();
    _sub = null;
    _channel?.sink.close();
    _channel = null;
    _pc?.close();
    _pc = null;
    _renderer.srcObject = null;
  }

  // ── 连接信令服务器 ─────────────────────────────────────────────────────────
  void _connectSignaling() {
    _reconnectTimer?.cancel();
    _resetConnections();

    if (mounted) {
      setState(() {
        _statusText = '连接中...';
        _connected = false;
      });
    }

    debugPrint('[DEBUG] 尝试连接 WebSocket: ${widget.serverUrl}');
    try {
      final channel = WebSocketChannel.connect(Uri.parse(widget.serverUrl));
      _channel = channel;

      debugPrint('[DEBUG] WebSocket 已创建，发送 register');
      channel.sink.add(jsonEncode({'type': 'register', 'role': 'receiver'}));

      _sub = channel.stream.listen(
        (data) {
          if (!mounted) return;
          if (data is! String) return;

          Map<String, dynamic> msg;
          try {
            msg = jsonDecode(data) as Map<String, dynamic>;
          } catch (_) {
            return;
          }

          _handleSignaling(msg);
        },
        onError: (e) {
          debugPrint('[WebRTC] WS 错误: $e');
          if (mounted) {
            setState(() {
              _connected = false;
              _statusText = '连接错误，3 秒后重试...';
            });
            _scheduleReconnect();
          }
        },
        onDone: () {
          debugPrint('[WebRTC] WS 断开');
          if (mounted) {
            setState(() {
              _connected = false;
              _statusText = '连接断开，3 秒后重试...';
            });
            _scheduleReconnect();
          }
        },
      );

      if (mounted) setState(() => _statusText = '等待 PC 推流...');
    } catch (e) {
      debugPrint('[WebRTC] 连接失败: $e');
      if (mounted) {
        setState(() => _statusText = '连接失败，3 秒后重试...');
        _scheduleReconnect();
      }
    }
  }

  // ── WebRTC 信令处理 ────────────────────────────────────────────────────────
  void _handleSignaling(Map<String, dynamic> msg) {
    final type = msg['type'] as String?;

    if (type == 'offer') {
      _handleOffer(msg);
    } else if (type == 'ice') {
      _handleIce(msg);
    } else if (type == 'sender_disconnected') {
      if (mounted) {
        setState(() {
          _connected = false;
          _statusText = '发送方已断开，等待重新推流...';
        });
      }
    }
  }

  Future<void> _handleOffer(Map<String, dynamic> msg) async {
    debugPrint('[DEBUG] 收到 offer，开始建立 PeerConnection');
    if (!mounted) return;
    setState(() => _statusText = '收到推流请求，建立连接...');

    // 关闭旧连接
    await _pc?.close();
    _pc = null;
    _renderer.srcObject = null;

    debugPrint('[DEBUG] 调用 createPeerConnection');
    final pc = await createPeerConnection(_iceServers);
    debugPrint('[DEBUG] PeerConnection 创建成功');
    _pc = pc;

    pc.onTrack = (RTCTrackEvent event) {
      if (!mounted) return;
      if (event.streams.isNotEmpty) {
        _renderer.srcObject = event.streams[0];
        setState(() {
          _connected = true;
          _statusText = '';
        });
      }
    };

    pc.onIceCandidate = (RTCIceCandidate candidate) {
      if (candidate.candidate == null) return;
      _channel?.sink.add(jsonEncode({
        'type': 'ice',
        'target': 'sender',
        'candidate': {
          'candidate': candidate.candidate,
          'sdpMid': candidate.sdpMid,
          'sdpMLineIndex': candidate.sdpMLineIndex,
        },
      }));
    };

    pc.onConnectionState = (RTCPeerConnectionState state) {
      if (!mounted) return;
      debugPrint('[WebRTC] 连接状态: $state');
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
        setState(() {
          _connected = true;
          _statusText = '';
        });
      } else if (state == RTCPeerConnectionState.RTCPeerConnectionStateDisconnected ||
          state == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
        setState(() {
          _connected = false;
          _statusText = '连接断开，等待重连...';
        });
      }
    };

    try {
      debugPrint('[DEBUG] 设置 RemoteDescription (offer)');
      final sdpMap = msg['sdp'] as Map<String, dynamic>;
      await pc.setRemoteDescription(
        RTCSessionDescription(
          sdpMap['sdp'] as String,
          sdpMap['type'] as String,
        ),
      );
      debugPrint('[DEBUG] 创建 answer');
      final answer = await pc.createAnswer();
      debugPrint('[DEBUG] 设置 LocalDescription (answer)');
      await pc.setLocalDescription(answer);

      _channel?.sink.add(jsonEncode({
        'type': 'answer',
        'sdp': {
          'sdp': answer.sdp,
          'type': answer.type,
        },
      }));
    } catch (e) {
      debugPrint('[WebRTC] offer 处理失败: $e');
      if (mounted) {
        setState(() => _statusText = '建立连接失败，请重试');
      }
    }
  }

  Future<void> _handleIce(Map<String, dynamic> msg) async {
    if (_pc == null) return;
    final c = msg['candidate'];
    if (c == null) return;
    try {
      final candidateMap = c as Map<String, dynamic>;
      await _pc!.addCandidate(RTCIceCandidate(
        candidateMap['candidate'] as String?,
        candidateMap['sdpMid'] as String?,
        candidateMap['sdpMLineIndex'] as int?,
      ));
    } catch (e) {
      debugPrint('[WebRTC] 添加 ICE candidate 失败: $e');
    }
  }

  void _scheduleReconnect() {
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) _connectSignaling();
    });
  }

  void _scheduleHideControls() {
    _controlsTimer?.cancel();
    _controlsTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _showControls = false);
    });
  }

  void _toggleControls() {
    setState(() => _showControls = !_showControls);
    if (_showControls) _scheduleHideControls();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        onTap: _toggleControls,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // 视频渲染层
            if (_rendererInitialized && _connected)
              RTCVideoView(
                _renderer,
                objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitContain,
              )
            else
              Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const CircularProgressIndicator(color: Color(0xFF00D4FF)),
                    const SizedBox(height: 16),
                    Text(
                      _statusText,
                      style: const TextStyle(
                          color: Colors.white54, fontSize: 14),
                    ),
                  ],
                ),
              ),

            // 控制按钮覆盖层
            AnimatedOpacity(
              opacity: _showControls ? 1.0 : 0.0,
              duration: const Duration(milliseconds: 300),
              child: IgnorePointer(
                ignoring: !_showControls,
                child: Container(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: [0.0, 0.3],
                      colors: [Colors.black54, Colors.transparent],
                    ),
                  ),
                  child: SafeArea(
                    child: Align(
                      alignment: Alignment.topRight,
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _ControlButton(
                              icon: Icons.refresh_rounded,
                              tooltip: '重新连接',
                              onTap: _connectSignaling,
                            ),
                            const SizedBox(width: 8),
                            _ControlButton(
                              icon: Icons.settings_rounded,
                              tooltip: '服务器设置',
                              onTap: widget.onOpenSettings,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ControlButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  const _ControlButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: Colors.black.withAlpha(140),
            borderRadius: BorderRadius.circular(22),
          ),
          child: Icon(icon, color: Colors.white, size: 22),
        ),
      ),
    );
  }
}
