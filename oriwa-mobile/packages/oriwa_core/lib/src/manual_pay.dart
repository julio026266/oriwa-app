import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'config.dart';
import 'models.dart';
import 'oriwa_api.dart';

typedef ManualPayment = ({String network, String phone, String txnId, int amount});

/// Manual mobile money: shows Oriwa's own MTN / Airtel number, then asks for the
/// transaction ID from the confirmation SMS. Oriwa Host checks it and confirms.
Future<ManualPayment?> askManualPayment(BuildContext context, AppConfig cfg,
    {required String title, int? fixedAmount, int suggestedAmount = 5000, String? phone, String? network}) {
  final nets = [if ((cfg.mtnNumber ?? '').isNotEmpty) 'MTN', if ((cfg.airtelNumber ?? '').isNotEmpty) 'AIRTEL'];
  var net = nets.contains(network) ? network! : (nets.isEmpty ? 'MTN' : nets.first);
  final amount = TextEditingController(text: '${fixedAmount ?? suggestedAmount}');
  final txn = TextEditingController();
  final from = TextEditingController(text: phone ?? '');
  String? error;

  return showModalBottomSheet<ManualPayment>(
    context: context, isScrollControlled: true, showDragHandle: true,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
    builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
      final number = cfg.momoNumber(net) ?? '';
      final amt = fixedAmount ?? int.tryParse(amount.text.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
      final ussd = net == 'MTN' ? '*165#' : '*185#';
      final netLabel = net == 'MTN' ? 'MTN MoMo' : 'Airtel Money';
      return Padding(
        padding: EdgeInsets.fromLTRB(18, 0, 18, 18 + MediaQuery.of(ctx).viewInsets.bottom),
        child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: kBrand)),
          const SizedBox(height: 10),
          if (nets.isEmpty)
            const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: Text(
                "Oriwa hasn't added its mobile money numbers yet. Pay in cash, or ask Oriwa support under Help.")),
          if (nets.isNotEmpty) ...[
            if (nets.length > 1) SegmentedButton<String>(
              segments: const [ButtonSegment(value: 'MTN', label: Text('MTN MoMo')), ButtonSegment(value: 'AIRTEL', label: Text('Airtel Money'))],
              selected: {net}, onSelectionChanged: (s) => set(() => net = s.first),
            ),
            if (fixedAmount == null) Padding(padding: const EdgeInsets.only(top: 10), child: TextField(
              controller: amount, keyboardType: TextInputType.number, onChanged: (_) => set(() {}),
              decoration: const InputDecoration(labelText: 'Amount (UGX)', border: OutlineInputBorder()))),
            Container(
              margin: const EdgeInsets.only(top: 12), padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: kAccent.withValues(alpha: .14), borderRadius: BorderRadius.circular(14)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('1. Send ${formatUgx(amt)} with $netLabel to', style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Row(children: [
                  Expanded(child: SelectableText(number, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w900, letterSpacing: .5))),
                  IconButton(tooltip: 'Copy number', icon: const Icon(Icons.copy), onPressed: () {
                    Clipboard.setData(ClipboardData(text: number.replaceAll(' ', '')));
                    ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('Number copied')));
                  }),
                ]),
                if ((cfg.momoName ?? '').isNotEmpty) Text('Registered name: ${cfg.momoName}', style: const TextStyle(color: Colors.black54)),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  icon: const Icon(Icons.dialpad), label: Text('Open $netLabel ($ussd)'),
                  onPressed: () async { try { await launchUrl(Uri(scheme: 'tel', path: ussd)); } catch (_) {} },
                ),
              ]),
            ),
            const SizedBox(height: 14),
            const Text('2. Type the transaction ID from the SMS you receive', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            TextField(controller: txn, textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(labelText: 'Transaction ID', hintText: 'e.g. 12345678901', border: OutlineInputBorder())),
            const SizedBox(height: 10),
            TextField(controller: from, keyboardType: TextInputType.phone,
                decoration: const InputDecoration(labelText: 'Number you sent from', hintText: '0772 123456', border: OutlineInputBorder())),
            if (error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(error!, style: const TextStyle(color: kBad))),
            const SizedBox(height: 14),
            SizedBox(width: double.infinity, child: FilledButton(
              style: FilledButton.styleFrom(backgroundColor: kAccent, foregroundColor: kAccentInk, padding: const EdgeInsets.all(15)),
              onPressed: () {
                final id = txn.text.replaceAll(RegExp(r'\s'), '');
                if (amt < 1) { set(() => error = 'Enter the amount you sent.'); return; }
                if (id.length < 6) { set(() => error = 'Type the transaction ID from your $netLabel SMS.'); return; }
                if (from.text.replaceAll(RegExp(r'[^0-9]'), '').length < 9) { set(() => error = 'Enter the number you sent the money from.'); return; }
                Navigator.pop(ctx, (network: net, phone: from.text.trim(), txnId: id, amount: amt));
              },
              child: const Text("I've sent the money"),
            )),
            const Padding(padding: EdgeInsets.only(top: 8), child: Text(
                'Oriwa checks the SMS and confirms your payment, usually within a few minutes.',
                style: TextStyle(color: Colors.black54, fontSize: 12.5))),
          ],
        ])),
      );
    }),
  );
}


// ------------------------------------------------------------------ automatic prompt (MTN / Airtel)
/// The network of a Ugandan number from its prefix: 077/078/076 → MTN, 070/074/075 → Airtel.
String? detectNetwork(String phone) {
  var d = phone.replaceAll(RegExp(r'[^0-9]'), '');
  if (d.startsWith('256')) d = d.substring(3);
  if (d.startsWith('0')) d = d.substring(1);
  if (d.length < 2) return null;
  final p = d.substring(0, 2);
  if (['76', '77', '78'].contains(p)) return 'MTN';
  if (['70', '74', '75'].contains(p)) return 'AIRTEL';
  return null;
}

typedef PromptPayment = ({String network, String phone, int amount});

/// Asks for the payer's number (and amount for top-ups). The network is picked
/// automatically from the number, so a PIN prompt goes to the right carrier.
Future<PromptPayment?> askPromptPayment(BuildContext context,
    {required String title, int? fixedAmount, int suggestedAmount = 5000, String? phone, String? network}) {
  final amount = TextEditingController(text: '${fixedAmount ?? suggestedAmount}');
  final ph = TextEditingController(text: phone ?? '');
  var net = detectNetwork(ph.text) ?? network ?? 'MTN';
  String? error;
  return showDialog<PromptPayment>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
    final amt = fixedAmount ?? int.tryParse(amount.text.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
    return AlertDialog(
      title: Text(title),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (fixedAmount == null) TextField(controller: amount, keyboardType: TextInputType.number, onChanged: (_) => set(() {}),
            decoration: const InputDecoration(labelText: 'Amount (UGX)')),
        TextField(controller: ph, keyboardType: TextInputType.phone, autofocus: fixedAmount != null,
            onChanged: (v) => set(() { net = detectNetwork(v) ?? net; error = null; }),
            decoration: const InputDecoration(labelText: 'Your mobile money number', hintText: '0772 123456')),
        const SizedBox(height: 10),
        SegmentedButton<String>(
          segments: const [ButtonSegment(value: 'MTN', label: Text('MTN MoMo')), ButtonSegment(value: 'AIRTEL', label: Text('Airtel Money'))],
          selected: {net}, onSelectionChanged: (s) => set(() => net = s.first),
        ),
        const SizedBox(height: 8),
        Text('You will get a ${net == 'MTN' ? 'MTN MoMo' : 'Airtel Money'} prompt on this phone. '
            'Enter your PIN to pay ${formatUgx(amt)}. No codes to dial.',
            style: const TextStyle(color: Colors.black54, fontSize: 12.5)),
        if (error != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(error!, style: const TextStyle(color: kBad))),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        FilledButton(onPressed: () {
          final digits = ph.text.replaceAll(RegExp(r'[^0-9]'), '');
          if (digits.length < 9) { set(() => error = 'Enter your mobile money number.'); return; }
          if (amt < 1) { set(() => error = 'Enter an amount.'); return; }
          final d = detectNetwork(ph.text);
          if (d != null && d != net) { set(() => error = 'That is ${d == 'MTN' ? 'an MTN' : 'an Airtel'} number.'); net = d; return; }
          Navigator.pop(ctx, (network: net, phone: ph.text.trim(), amount: amt));
        }, child: const Text('Send prompt')),
      ],
    );
  }));
}

/// After a prompt is sent: "enter your PIN" screen that confirms by itself.
/// Returns 'successful', 'failed' or 'pending' (closed before the network answered).
Future<String> waitForPayment(BuildContext context, OriwaApi api, PaymentStart start) async {
  if (start.done) return 'successful';
  final ref = start.txRef;
  if (ref == null) return 'pending';
  var result = 'pending';
  await showDialog<void>(context: context, barrierDismissible: false, builder: (ctx) => _PaymentWait(
    api: api, txRef: ref, firstMessage: start.message, onResult: (r) => result = r));
  return result;
}

class _PaymentWait extends StatefulWidget {
  const _PaymentWait({required this.api, required this.txRef, required this.firstMessage, required this.onResult});
  final OriwaApi api;
  final String txRef, firstMessage;
  final void Function(String) onResult;
  @override
  State<_PaymentWait> createState() => _PaymentWaitState();
}

class _PaymentWaitState extends State<_PaymentWait> {
  String status = 'pending';
  late String message = widget.firstMessage;
  int checks = 0;
  bool _alive = true;

  @override
  void initState() {
    super.initState();
    _loop();
  }

  Future<void> _loop() async {
    while (_alive && status == 'pending' && checks < 45) {          // about 3 minutes
      await Future<void>.delayed(const Duration(seconds: 4));
      if (!_alive) return;
      checks++;
      try {
        final r = await widget.api.paymentStatus(widget.txRef);
        if (!_alive) return;
        setState(() {
          status = r.status;
          if (r.status != 'pending' && r.message.isNotEmpty) message = r.message;
        });
      } catch (_) {}
    }
    widget.onResult(status);
  }

  @override
  void dispose() {
    _alive = false;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final done = status != 'pending';
    return AlertDialog(
      title: Text(status == 'successful' ? 'Payment received' : status == 'failed' ? 'Payment not completed' : 'Check your phone'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        if (!done) const Padding(padding: EdgeInsets.all(8), child: CircularProgressIndicator(color: kAccent)),
        if (done) Icon(status == 'successful' ? Icons.check_circle : Icons.error, size: 56, color: status == 'successful' ? kGood : kBad),
        const SizedBox(height: 8),
        Text(message, textAlign: TextAlign.center),
      ]),
      actions: [
        TextButton(
          onPressed: () { widget.onResult(status); Navigator.pop(context); },
          child: Text(done ? 'OK' : 'Close'),
        ),
      ],
    );
  }
}
