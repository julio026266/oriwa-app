import 'dart:async';
import 'package:flutter/material.dart';

import 'config.dart';
import 'models.dart';
import 'oriwa_api.dart';
import 'oriwa_map.dart';

/// A live chat thread — used for rider ↔ captain trip chat and for support chats with Oriwa Host.
class ChatPage extends StatefulWidget {
  const ChatPage({super.key, required this.title, this.subtitle, required this.stream, required this.onSend,
      required this.mine, this.phone, this.closedNote, this.labels = const {}});
  final String title;
  final String? subtitle;
  final Stream<List<ChatLine>> stream;
  final Future<void> Function(String body) onSend;
  /// sender_role values that are "me" (shown on the right).
  final Set<String> mine;
  /// Shows a call button when set.
  final String? phone;
  /// When set, sending is disabled and this note is shown.
  final String? closedNote;
  /// sender_role → display name.
  final Map<String, String> labels;

  /// Trip chat between the rider and the captain (opens on acceptance, closes when the trip ends).
  static Route<void> trip({required OriwaApi api, required Trip trip, required String myRole,
      required String otherName, String? otherPhone}) =>
      MaterialPageRoute(builder: (_) => ChatPage(
            title: otherName,
            subtitle: '${trip.pickupLabel ?? 'Pickup'} → ${trip.dropoffLabel ?? 'Drop-off'}',
            stream: api.watchTripChat(trip.id),
            onSend: (b) => api.sendTripMessage(trip.id, b),
            mine: {myRole},
            phone: otherPhone,
            labels: const {'rider': 'Passenger', 'captain': 'Captain', 'host': 'Oriwa Host'},
          ));

  /// Support conversation with Oriwa Host. [asHost] flips the sides for the Host app.
  static Route<void> support({required OriwaApi api, required String ticketId, required String subject,
      bool asHost = false, String? phone, String? name}) =>
      MaterialPageRoute(builder: (_) => ChatPage(
            title: asHost ? (name ?? 'Conversation') : 'Oriwa Host',
            subtitle: subject,
            stream: api.watchSupportChat(ticketId),
            onSend: (b) => api.sendSupportMessage(ticketId, b),
            mine: {asHost ? 'host' : 'user'},
            phone: phone,
            labels: {'host': 'Oriwa Host', 'user': asHost ? (name ?? 'User') : 'You'},
          ));

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final _text = TextEditingController();
  final _scroll = ScrollController();
  bool sending = false;

  Future<void> _send() async {
    final b = _text.text.trim();
    if (b.isEmpty) return;
    setState(() => sending = true);
    try {
      await widget.onSend(b);
      _text.clear();
    } on OriwaException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  String _time(DateTime? d) => d == null ? '' : '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: const Color(0xFFF2F5F1),
        appBar: AppBar(
          backgroundColor: kBrand, foregroundColor: Colors.white,
          title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(widget.title, style: const TextStyle(fontWeight: FontWeight.w800)),
            if (widget.subtitle != null) Text(widget.subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: Colors.white70)),
          ]),
          actions: [
            if (widget.phone != null && widget.phone!.isNotEmpty)
              IconButton(icon: const Icon(Icons.call), tooltip: 'Call', onPressed: () => callNumber(widget.phone)),
          ],
        ),
        body: Column(children: [
          Expanded(child: StreamBuilder<List<ChatLine>>(
            stream: widget.stream,
            builder: (context, snap) {
              final lines = snap.data ?? const <ChatLine>[];
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
              });
              if (lines.isEmpty) {
                return Center(child: Padding(padding: const EdgeInsets.all(32), child: Text(
                    snap.connectionState == ConnectionState.waiting ? 'Loading…' : 'No messages yet. Say hello 👋',
                    style: const TextStyle(color: Colors.black54))));
              }
              return ListView.builder(
                controller: _scroll,
                padding: const EdgeInsets.all(12),
                itemCount: lines.length,
                itemBuilder: (_, i) {
                  final m = lines[i];
                  final me = widget.mine.contains(m.role);
                  return Align(
                    alignment: me ? Alignment.centerRight : Alignment.centerLeft,
                    child: Container(
                      constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * .78),
                      margin: const EdgeInsets.symmetric(vertical: 4),
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
                      decoration: BoxDecoration(
                        color: me ? kBrand : Colors.white,
                        borderRadius: BorderRadius.only(
                          topLeft: const Radius.circular(14), topRight: const Radius.circular(14),
                          bottomLeft: Radius.circular(me ? 14 : 3), bottomRight: Radius.circular(me ? 3 : 14)),
                        boxShadow: const [BoxShadow(color: Colors.black12, blurRadius: 3)],
                      ),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        if (!me) Text(widget.labels[m.role] ?? m.role,
                            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: kBrand2)),
                        Text(m.body, style: TextStyle(color: me ? Colors.white : Colors.black87, fontSize: 15)),
                        Align(alignment: Alignment.bottomRight, child: Text(_time(m.at),
                            style: TextStyle(fontSize: 10, color: me ? Colors.white60 : Colors.black45))),
                      ]),
                    ),
                  );
                },
              );
            },
          )),
          SafeArea(top: false, child: Container(
            color: Colors.white,
            padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
            child: widget.closedNote != null
                ? Padding(padding: const EdgeInsets.all(8), child: Text(widget.closedNote!, textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.black54)))
                : Row(children: [
                    Expanded(child: TextField(
                      controller: _text, minLines: 1, maxLines: 4, textCapitalization: TextCapitalization.sentences,
                      onSubmitted: (_) => _send(),
                      decoration: InputDecoration(hintText: 'Message', isDense: true, filled: true,
                          fillColor: const Color(0xFFF2F5F1),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: BorderSide.none)),
                    )),
                    const SizedBox(width: 6),
                    IconButton.filled(
                      style: IconButton.styleFrom(backgroundColor: kAccent, foregroundColor: kAccentInk),
                      onPressed: sending ? null : _send, icon: const Icon(Icons.send)),
                  ]),
          )),
        ]),
      );
}

/// Call + chat buttons for a live trip. Loads the other party's number on demand.
class TripContactBar extends StatefulWidget {
  const TripContactBar({super.key, required this.api, required this.trip, required this.myRole});
  final OriwaApi api;
  final Trip trip;
  final String myRole; // 'rider' | 'captain'
  @override
  State<TripContactBar> createState() => _TripContactBarState();
}

class _TripContactBarState extends State<TripContactBar> {
  Map<String, dynamic>? contact;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(TripContactBar old) {
    super.didUpdateWidget(old);
    if (old.trip.id != widget.trip.id || (contact == null && widget.trip.contactOpen)) _load();
  }

  Future<void> _load() async {
    if (!widget.trip.contactOpen) return;
    try {
      final c = await widget.api.tripContact(widget.trip.id);
      if (mounted) setState(() => contact = c);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.trip.contactOpen) return const SizedBox.shrink();
    final name = (contact?['name'] as String?) ?? (widget.myRole == 'rider' ? 'Your captain' : widget.trip.riderName);
    final phone = contact?['phone'] as String?;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Row(children: [
        Expanded(child: OutlinedButton.icon(
          style: OutlinedButton.styleFrom(foregroundColor: kBrand, padding: const EdgeInsets.all(12)),
          onPressed: phone == null || phone.isEmpty
              ? () => ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('No phone number on file — use chat.')))
              : () => callNumber(phone),
          icon: const Icon(Icons.call), label: Text(widget.myRole == 'rider' ? 'Call captain' : 'Call passenger'),
        )),
        const SizedBox(width: 8),
        Expanded(child: FilledButton.icon(
          style: FilledButton.styleFrom(backgroundColor: kBrand, padding: const EdgeInsets.all(12)),
          onPressed: () => Navigator.of(context).push(ChatPage.trip(api: widget.api, trip: widget.trip,
              myRole: widget.myRole, otherName: name, otherPhone: phone)),
          icon: const Icon(Icons.chat_bubble_outline), label: const Text('Chat'),
        )),
      ]),
    );
  }
}
