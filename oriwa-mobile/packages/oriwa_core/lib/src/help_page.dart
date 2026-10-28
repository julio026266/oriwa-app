import 'package:flutter/material.dart';

import 'config.dart';
import 'models.dart';
import 'oriwa_api.dart';
import 'chat_page.dart';

// =====================================================================
// Help & Support — used by Oriwa Rides and Oriwa Captain; Host replies in-app
// =====================================================================

class HelpPage extends StatefulWidget {
  const HelpPage({super.key, required this.app, this.tripId});
  final String app;
  final String? tripId;
  @override
  State<HelpPage> createState() => _HelpPageState();
}

class _HelpPageState extends State<HelpPage> {
  final api = OriwaApi();
  final _subject = TextEditingController();
  final _body = TextEditingController();
  List<SupportTicket>? tickets;
  bool sending = false;

  @override
  void initState() {
    super.initState();
    if (widget.tripId != null) _subject.text = 'Problem with a trip';
    _load();
  }

  Future<void> _load() async {
    try {
      final t = await api.myTickets();
      if (mounted) setState(() => tickets = t);
    } catch (_) {
      if (mounted) setState(() => tickets = const []);
    }
  }

  Future<void> _send() async {
    setState(() => sending = true);
    try {
      await api.submitTicket(widget.app, _subject.text.trim(), _body.text.trim(), tripId: widget.tripId);
      _subject.clear(); _body.clear();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Sent — Oriwa Host will reply here.')));
      _load();
    } on OriwaException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Help & Support'), backgroundColor: kBrand, foregroundColor: Colors.white),
        body: RefreshIndicator(onRefresh: _load, child: ListView(padding: const EdgeInsets.all(16), children: [
          const Text('Chat with Oriwa Host', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          const SizedBox(height: 10),
          TextField(controller: _subject, decoration: const InputDecoration(labelText: 'Subject', border: OutlineInputBorder())),
          const SizedBox(height: 10),
          TextField(controller: _body, minLines: 3, maxLines: 6, maxLength: 2000,
              decoration: const InputDecoration(labelText: 'Describe the problem', border: OutlineInputBorder())),
          FilledButton(style: FilledButton.styleFrom(backgroundColor: kBrand, padding: const EdgeInsets.all(15)),
              onPressed: sending ? null : _send, child: Text(sending ? 'Sending…' : 'Send')),
          const SizedBox(height: 22),
          const Text('Your requests', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          if (tickets == null) const Center(child: Padding(padding: EdgeInsets.all(20), child: CircularProgressIndicator())),
          if (tickets != null && tickets!.isEmpty) const Text('No requests yet.', style: TextStyle(color: Colors.black54)),
          for (final k in tickets ?? const <SupportTicket>[]) Card(
            elevation: 0, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: const BorderSide(color: Color(0xFFE1E6DF))),
            child: InkWell(borderRadius: BorderRadius.circular(12),
              onTap: () async {
                await Navigator.of(context).push(ChatPage.support(api: api, ticketId: k.id, subject: k.subject));
                _load();
              },
              child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text(k.subject, style: const TextStyle(fontWeight: FontWeight.w800))),
                Text(k.status, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12,
                    color: k.status == 'open' ? kWarn : k.status == 'answered' ? kGood : Colors.black45)),
              ]),
              const SizedBox(height: 4),
              Text(k.body),
              if (k.reply != null) Container(
                margin: const EdgeInsets.only(top: 8), padding: const EdgeInsets.all(10), width: double.infinity,
                decoration: BoxDecoration(color: const Color(0xFFE7F5EE), borderRadius: BorderRadius.circular(10)),
                child: Text('Oriwa Host: ${k.reply}', style: const TextStyle(color: kBrand, fontWeight: FontWeight.w600)),
              ),
              Align(alignment: Alignment.centerRight, child: Row(mainAxisSize: MainAxisSize.min, children: [
                if (k.status != 'closed') TextButton(
                    onPressed: () async { try { await api.closeTicket(k.id); _load(); } catch (_) {} },
                    child: const Text('Mark as solved')),
                const Text('Open chat', style: TextStyle(color: kBrand, fontWeight: FontWeight.w800)),
                const Icon(Icons.chevron_right, color: kBrand),
              ])),
            ]))),
          ),
        ])),
      );
}
