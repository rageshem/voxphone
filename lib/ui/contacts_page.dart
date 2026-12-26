import 'package:flutter/material.dart';

import '../sip/models.dart';
import '../state/app_scope.dart';
import '../theme/glass.dart';

class ContactsPage extends StatefulWidget {
  const ContactsPage({super.key});
  @override
  State<ContactsPage> createState() => _ContactsPageState();
}

class _ContactsPageState extends State<ContactsPage> {
  String _q = '';

  Future<void> _edit(Contact? existing) async {
    final app = AppScope.of(context);
    final name = TextEditingController(text: existing?.name ?? '');
    final num = TextEditingController(text: existing?.number ?? '');
    String? err;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 16),
                    title: Text(existing == null ? 'New contact' : 'Edit contact'),
          content: SizedBox(
            width: double.maxFinite,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const SizedBox(height: 6),
              TextField(controller: name, autofocus: true, decoration: const InputDecoration(labelText: 'Name')),
              const SizedBox(height: 10),
              TextField(controller: num, decoration: const InputDecoration(labelText: 'Number or SIP address')),
              if (err != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(err!, style: TextStyle(color: P.bad))),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(
              onPressed: () {
                final n = name.text.trim();
                final d = num.text.trim();
                if (n.isEmpty || n.length > 80) {
                  set(() => err = 'Enter a name (up to 80 characters).');
                  return;
                }
                if (buildDialUri(d, 'x.invalid') == null) {
                  set(() => err = 'That number or address is not valid.');
                  return;
                }
                app.saveContact(Contact(id: existing?.id ?? DateTime.now().microsecondsSinceEpoch.toString(), name: n, number: d));
                Navigator.pop(ctx);
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    Future.delayed(const Duration(milliseconds: 600), () {
      name.dispose();
      num.dispose();
    }); // the dialog is still fading out
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final q = _q.toLowerCase();
    final list = app.contacts.where((c) => c.name.toLowerCase().contains(q) || c.number.contains(q)).toList();
    return Glass(
      radius: 24,
      padding: const EdgeInsets.fromLTRB(10, 12, 10, 6),
      child: Column(children: [
        Row(children: [
          const Expanded(child: Text('Contacts', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600))),
          IconButton.filled(onPressed: () => _edit(null), tooltip: 'Add contact', icon: const Icon(Icons.person_add_alt_1_rounded, size: 18)),
        ]),
        const SizedBox(height: 6),
        TextField(
          onChanged: (v) => setState(() => _q = v),
          decoration: const InputDecoration(hintText: 'Search', isDense: true, prefixIcon: Icon(Icons.search_rounded, size: 18)),
        ),
        const Divider(height: 16),
        Expanded(
          child: list.isEmpty
              ? Center(child: Text('No contacts.', style: TextStyle(color: P.muted)))
              : ListView.builder(
                  itemCount: list.length,
                  itemBuilder: (_, i) {
                    final c = list[i];
                    return ListTile(
                      dense: true,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 2),
                      minLeadingWidth: 28,
                      horizontalTitleGap: 8,
                      leading: CircleAvatar(
                          radius: 15,
                          backgroundColor: P.accent.withValues(alpha: 0.3),
                          child: Text(c.name.isEmpty ? '?' : c.name.characters.first.toUpperCase())),
                      title: Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(c.number, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: P.muted)),
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        PopupMenuButton<String>(
                          tooltip: 'More',
                          padding: EdgeInsets.zero,
                          iconSize: 20,
                          onSelected: (v) => v == 'edit' ? _edit(c) : app.deleteContact(c),
                          itemBuilder: (_) => const [
                            PopupMenuItem(value: 'edit', child: Text('Edit')),
                            PopupMenuItem(value: 'delete', child: Text('Delete')),
                          ],
                        ),
                        IconButton(
                          icon: Icon(Icons.call_rounded, color: P.good, size: 20),
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints.tightFor(width: 34, height: 34),
                          tooltip: 'Call',
                          onPressed: () async {
                            final err = await app.dial(c.number);
                            if (err != null && context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
                            }
                          },
                        ),
                      ]),
                    );
                  },
                ),
        ),
      ]),
    );
  }
}
