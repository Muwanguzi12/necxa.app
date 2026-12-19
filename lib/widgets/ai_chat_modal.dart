import 'dart:ui';
import 'package:flutter/material.dart';
import '../app_state.dart';
import '../services/necxa_assistant_index_service.dart';
import '../theme.dart';

class AiChatModal extends StatefulWidget {
  final AppState state;
  const AiChatModal({super.key, required this.state});

  @override
  State<AiChatModal> createState() => _AiChatModalState();
}

class _AiChatModalState extends State<AiChatModal> {
  final TextEditingController _msgCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();

  String _selectedLang = 'English';
  final List<String> _languages = const [
    'English',
    'Swahili',
    'Luganda',
    'French',
    'Arabic',
    'Somali',
    'Amharic',
  ];

  @override
  void dispose() {
    _msgCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _sendPrompt(String prompt) {
    final trimmed = prompt.trim();
    if (trimmed.isEmpty) return;
    widget.state.askNecxa(trimmed, language: _selectedLang);
    _scrollToBottom();
  }

  void _send() {
    if (_msgCtrl.text.trim().isEmpty) return;
    final query = _msgCtrl.text.trim();
    _msgCtrl.clear();
    _sendPrompt(query);
  }

  void _scrollToBottom() {
    Future.delayed(const Duration(milliseconds: 120), () {
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.animateTo(
          _scrollCtrl.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _handleAction(NecxaAssistantAction action) {
    if (action.isNavigationAction) {
      Navigator.of(context).pop();
      action.execute(widget.state, language: _selectedLang);
      return;
    }
    action.execute(widget.state, language: _selectedLang);
    _scrollToBottom();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: MediaQuery.of(context).size.height * 0.85,
      decoration: BoxDecoration(
        color: C.bg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(40)),
        border: Border(top: BorderSide(color: C.dim)),
      ),
      child: ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(40)),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
          child: Column(
            children: [
              _buildHeader(),
              _buildQuickIndexBar(),
              Expanded(child: _buildChatList()),
              _buildInputArea(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return ListenableBuilder(
      listenable: widget.state,
      builder: (context, _) {
        final snapshot = widget.state.assistantIndexSnapshot;
        return Container(
          padding: const EdgeInsets.fromLTRB(24, 20, 16, 16),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: C.dim)),
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.blue.withAlpha(26),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.auto_awesome,
                  color: Colors.blue,
                  size: 20,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'NECXA AI ASSISTANT',
                      style: syne(sz: 14, w: FontWeight.w800, ls: 2, c: C.text),
                    ),
                    Text(
                      'Index: ${snapshot.activeScreenLabel} · ${snapshot.filteredProperties}/${snapshot.totalProperties} listings · 9 App Guides',
                      style: dm(sz: 10, c: C.dim),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: Icon(Icons.close, color: C.dim),
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildQuickIndexBar() {
    return Container(
      height: 46,
      decoration: BoxDecoration(
        color: C.card,
        border: Border(bottom: BorderSide(color: C.border)),
      ),
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
        children: [
          _QuickIndexChip(
            label: 'All Features (1–9)',
            accent: Colors.blue,
            onTap: () => _sendPrompt('Explain Necxa app features'),
          ),
          _QuickIndexChip(
            label: 'Property Index',
            accent: C.brand,
            onTap: () => _sendPrompt('Show property index'),
          ),
          _QuickIndexChip(
            label: 'Safety & Anti-Fraud',
            accent: C.green,
            onTap: () =>
                _sendPrompt('How does Necxa prevent fraud and keep users safe?'),
          ),
          for (final entry in NecxaAssistantIndexService.featureIndex)
            _QuickIndexChip(
              label: '${entry.order}. ${entry.title}',
              onTap: () => _sendPrompt('Explain ${entry.title}'),
            ),
        ],
      ),
    );
  }

  Widget _buildChatList() {
    return ListenableBuilder(
      listenable: widget.state,
      builder: (context, _) {
        final logs = widget.state.chatLog;
        if (logs.isEmpty) return _buildIntro();

        return ListView.builder(
          controller: _scrollCtrl,
          padding: const EdgeInsets.all(24),
          itemCount: logs.length + (widget.state.isAiThinking ? 1 : 0),
          itemBuilder: (context, i) {
            if (i == logs.length) return _buildThinking();
            final msg = logs[i];
            final isUser = msg.senderId != 'necxa-ai';
            final actions = isUser
                ? const <NecxaAssistantAction>[]
                : (widget.state.aiMessageActions[msg.id] ??
                      const <NecxaAssistantAction>[]);
            return _ChatBubble(
              text: msg.text,
              isUser: isUser,
              actions: actions,
              onActionTap: _handleAction,
            );
          },
        );
      },
    );
  }

  Widget _buildIntro() {
    final snapshot = widget.state.assistantIndexSnapshot;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.bolt, color: Colors.blue.withAlpha(51), size: 58),
            const SizedBox(height: 18),
            Text(
              'HOW CAN I ASSIST YOU?',
              style: syne(sz: 12, w: FontWeight.w800, ls: 4, c: C.dim),
            ),
            const SizedBox(height: 8),
            Text(
              snapshot.isAuthenticated
                  ? '${snapshot.activeScreenLabel} Index (${snapshot.totalProperties} listings) · Escrow & Anti-Fraud Protected'
                  : 'Sign in for verified Property Indexes · Transport to Chat Guide',
              textAlign: TextAlign.center,
              style: dm(sz: 11, c: C.dim),
            ),
            const SizedBox(height: 20),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              decoration: BoxDecoration(
                color: C.text.withAlpha(13),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: C.dim),
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  value: _selectedLang,
                  icon: Icon(Icons.arrow_drop_down, color: C.dim),
                  dropdownColor: C.bg,
                  style: dm(sz: 12, c: C.sub),
                  onChanged: (String? newValue) {
                    if (newValue != null) {
                      setState(() {
                        _selectedLang = newValue;
                      });
                    }
                  },
                  items: _languages.map<DropdownMenuItem<String>>((
                    String value,
                  ) {
                    return DropdownMenuItem<String>(
                      value: value,
                      child: Text(value),
                    );
                  }).toList(),
                ),
              ),
            ),
            const SizedBox(height: 20),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                ActionChip(
                  label: Text(
                    'Explain Necxa App Features',
                    style: dm(sz: 11, w: FontWeight.w700, c: C.text),
                  ),
                  backgroundColor: Colors.blue.withAlpha(32),
                  side: BorderSide(color: Colors.blue.withAlpha(90)),
                  onPressed: () => _sendPrompt('Explain Necxa app features'),
                ),
                ActionChip(
                  label: Text(
                    'Inspect Property Index',
                    style: dm(sz: 11, w: FontWeight.w700, c: C.text),
                  ),
                  backgroundColor: C.brand.withAlpha(28),
                  side: BorderSide(color: C.brand.withAlpha(90)),
                  onPressed: () => _sendPrompt('Show property index'),
                ),
                ActionChip(
                  label: Text(
                    'Safety & Anti-Fraud',
                    style: dm(sz: 11, w: FontWeight.w700, c: C.text),
                  ),
                  backgroundColor: C.green.withAlpha(24),
                  side: BorderSide(color: C.green.withAlpha(90)),
                  onPressed: () => _sendPrompt(
                    'How does Necxa prevent fraud and keep users safe?',
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildThinking() {
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: const BoxDecoration(
              color: Colors.blue,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            'Necxa is thinking...',
            style: dm(sz: 12, c: C.dim, fs: FontStyle.italic),
          ),
        ],
      ),
    );
  }

  Widget _buildInputArea() {
    return Container(
      padding: EdgeInsets.fromLTRB(
        20,
        16,
        20,
        MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      decoration: BoxDecoration(
        color: Colors.black,
        border: Border(top: BorderSide(color: C.dim)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: C.text.withAlpha(13),
                borderRadius: BorderRadius.circular(16),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                controller: _msgCtrl,
                style: dm(sz: 14),
                onSubmitted: (_) => _send(),
                decoration: InputDecoration(
                  hintText: 'Ask about Property index or any Necxa feature...',
                  hintStyle: dm(sz: 13, c: C.dim),
                  border: InputBorder.none,
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          GestureDetector(
            onTap: _send,
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: const BoxDecoration(
                color: Colors.blue,
                shape: BoxShape.circle,
              ),
              child: Icon(Icons.send_rounded, color: C.text, size: 20),
            ),
          ),
        ],
      ),
    );
  }
}

class _QuickIndexChip extends StatelessWidget {
  final String label;
  final Color? accent;
  final VoidCallback onTap;

  const _QuickIndexChip({
    required this.label,
    this.accent,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = accent ?? C.sub;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
          decoration: BoxDecoration(
            color: color.withAlpha(22),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: color.withAlpha(80)),
          ),
          child: Text(
            label,
            style: dm(sz: 11, w: FontWeight.w700, c: C.text),
          ),
        ),
      ),
    );
  }
}

class _ChatBubble extends StatelessWidget {
  final String text;
  final bool isUser;
  final List<NecxaAssistantAction> actions;
  final void Function(NecxaAssistantAction) onActionTap;

  const _ChatBubble({
    required this.text,
    required this.isUser,
    required this.actions,
    required this.onActionTap,
  });

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(bottom: 20),
        padding: const EdgeInsets.all(16),
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.82,
        ),
        decoration: BoxDecoration(
          color: isUser ? Colors.blue.withAlpha(26) : C.text.withAlpha(13),
          borderRadius: BorderRadius.circular(18).copyWith(
            bottomRight: isUser ? Radius.zero : null,
            bottomLeft: !isUser ? Radius.zero : null,
          ),
          border: Border.all(
            color: isUser ? Colors.blue.withAlpha(51) : C.text.withAlpha(13),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              text,
              style: dm(sz: 14, h: 1.5, c: isUser ? C.text : C.sub),
            ),
            if (actions.isNotEmpty) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final action in actions)
                    InkWell(
                      onTap: () => onActionTap(action),
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.blue.withAlpha(24),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Colors.blue.withAlpha(90)),
                        ),
                        child: Text(
                          action.label,
                          style: dm(sz: 11, w: FontWeight.w700, c: C.text),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}



