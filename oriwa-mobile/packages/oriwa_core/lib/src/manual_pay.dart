import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'config.dart';
import 'models.dart';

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
