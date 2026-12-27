// Kerb: body of the Monzo sync settings page. Plain Material widgets and an
// injected MonzoService, so it is widget-tested on its own.

import 'package:budget/kerb/monzo/monzo_models.dart';
import 'package:budget/kerb/monzo/own_accounts.dart';
import 'package:budget/kerb/monzo/monzo_service.dart';
import 'package:budget/kerb/monzo/sync_review.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class MonzoSettingsBody extends StatefulWidget {
  const MonzoSettingsBody({required this.service, super.key});

  final MonzoService service;

  @override
  State<MonzoSettingsBody> createState() => _MonzoSettingsBodyState();
}

class _MonzoSettingsBodyState extends State<MonzoSettingsBody> {
  final TextEditingController _clientId = TextEditingController();
  final TextEditingController _clientSecret = TextEditingController();
  final TextEditingController _ownPayees = TextEditingController();
  bool _editingCredentials = false;
  bool _busy = false;
  List<SyncReview> _reviews = const [];

  MonzoService get _service => widget.service;

  @override
  void initState() {
    super.initState();
    _service.status.addListener(_loadReviews);
    _load();
  }

  Future<void> _loadReviews() async {
    final List<SyncReview> all = await _service.reviews();
    if (mounted) setState(() => _reviews = all);
  }

  Future<void> _load() async {
    final List<String> own = await _service.ownPayees();
    if (mounted && _ownPayees.text.isEmpty) _ownPayees.text = own.join("\n");
    final MonzoStatus s = await _service.refreshStatus();
    if (s.isConnected && s.balance == null) {
      try {
        await _service.loadBalance();
      } catch (_) {
        // Balance is a nice-to-have; status shows sync errors.
      }
    }
  }

  @override
  void dispose() {
    _service.status.removeListener(_loadReviews);
    _clientId.dispose();
    _clientSecret.dispose();
    _ownPayees.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveCredentials() => _run(() async {
        final String id = _clientId.text.trim();
        final String secret = _clientSecret.text.trim();
        if (id.isEmpty || secret.isEmpty) {
          _snack("Enter both the client ID and the client secret.");
          return;
        }
        await _service.saveCredentials(id, secret);
        _clientId.clear();
        _clientSecret.clear();
        if (mounted) setState(() => _editingCredentials = false);
      });

  Future<void> _disconnect() async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text("Disconnect Monzo?"),
        content: const Text(
            "This deletes the client ID, client secret and Monzo tokens from "
            "this phone's Keychain. Transactions already imported stay in Kerb. "
            "To fully revoke access, also remove Kerb in the Monzo app."),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text("Cancel"),
          ),
          TextButton(
            key: const Key("monzo-disconnect-confirm"),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text("Disconnect"),
          ),
        ],
      ),
    );
    if (ok == true) await _run(_service.disconnect);
  }

  Future<void> _chooseAccount() => _run(() async {
        final List<MonzoAccount> accounts;
        try {
          accounts = await _service.currentAccounts();
        } catch (_) {
          _snack("Couldn't load accounts from Monzo.");
          return;
        }
        if (!mounted) return;
        if (accounts.length <= 1) {
          _snack("Only one current account found.");
          return;
        }
        final MonzoAccount? picked = await showDialog<MonzoAccount>(
          context: context,
          builder: (context) => SimpleDialog(
            title: const Text("Account to sync"),
            children: [
              for (final MonzoAccount a in accounts)
                SimpleDialogOption(
                  onPressed: () => Navigator.of(context).pop(a),
                  child: Text(a.label),
                ),
            ],
          ),
        );
        if (picked == null) return;
        await _service.chooseAccount(picked);
        await _service.syncNow();
      });

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<MonzoStatus>(
      valueListenable: _service.status,
      builder: (context, status, _) {
        final bool needsCredentials =
            status.phase == MonzoPhase.notSetUp || _editingCredentials;
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _StatusCard(status: status),
              for (final SyncReview r in _reviews) _reviewCard(r),
              const SizedBox(height: 16),
              // What to do next comes first, whatever the state.
              if (needsCredentials)
                ..._credentialFields(status)
              else ...[
                ..._actions(status),
                const SizedBox(height: 16),
                _CredentialsSaved(
                  onChange: () => setState(() => _editingCredentials = true),
                ),
              ],
              const SizedBox(height: 8),
              _RedirectPicker(
                value: status.redirectUri,
                onChanged: _busy || status.isConnected
                    ? null
                    : (v) => _run(() => _service.setRedirectUri(v)),
              ),
              if (needsCredentials) ...[
                const SizedBox(height: 12),
                ..._actions(status),
              ],
              const SizedBox(height: 24),
              ..._ownAccountFields(status),
              const SizedBox(height: 16),
              const _Explainer(),
            ],
          ),
        );
      },
    );
  }

  // Kerb: a payment sync couldn't place for certain. One row was kept.
  Widget _reviewCard(SyncReview r) => Card(
        key: Key("monzo-review-${r.id}"),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text("Check this payment",
                  style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 4),
              Text(r.text),
              Wrap(spacing: 8, children: [
                TextButton(
                  key: Key("monzo-review-ok-${r.id}"),
                  onPressed: _busy
                      ? null
                      : () => _run(() async {
                            await _service.confirmReview(r);
                            await _loadReviews();
                          }),
                  child: Text(r.yes),
                ),
                if (r.no case final String no)
                  TextButton(
                    key: Key("monzo-review-split-${r.id}"),
                    onPressed: _busy
                        ? null
                        : () => _run(() async {
                              await _service.splitReview(r);
                              await _loadReviews();
                            }),
                    child: Text(no),
                  ),
              ]),
            ],
          ),
        ),
      );

  // Kerb: transfers to his own accounts elsewhere are not spending.
  List<Widget> _ownAccountFields(MonzoStatus status) => [
        Text("Your accounts at other banks",
            style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 4),
        const Text(
            "Money moved to these (one payee name per line, as Monzo shows "
            "it, e.g. a bank or crypto exchange) isn't counted as spending. "
            "Transfers to an account in your own name are spotted "
            "automatically."),
        const SizedBox(height: 8),
        TextField(
          key: const Key("monzo-own-payees"),
          controller: _ownPayees,
          minLines: 2,
          maxLines: 6,
          decoration: const InputDecoration(border: OutlineInputBorder()),
        ),
        const SizedBox(height: 8),
        OutlinedButton(
          key: const Key("monzo-own-payees-save"),
          onPressed: _busy
              ? null
              : () => _run(() async {
                    await _service
                        .setOwnPayees(OwnAccounts.parse(_ownPayees.text));
                    if (status.isConnected) await _service.syncNow();
                    _snack("Saved.");
                  }),
          child: const Text("Save accounts"),
        ),
      ];

  List<Widget> _credentialFields(MonzoStatus status) => [
        Text("Your Monzo developer client",
            style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 4),
        const Text(
            "1. Sign in at developers.monzo.com with your Monzo email.\n"
            "2. Tap Clients, then New OAuth Client. Name it Kerb, paste in the "
            "redirect URL and set Confidentiality to Confidential.\n"
            "3. Copy its client ID and secret here. They're stored only in "
            "this phone's Keychain."),
        Wrap(spacing: 8, children: [
          TextButton(
            key: const Key("monzo-developers"),
            onPressed: () async {
              if (!await _service.openDeveloperSite()) {
                _snack("Couldn't open Safari.");
              }
            },
            child: const Text("Open developers.monzo.com"),
          ),
          TextButton(
            key: const Key("monzo-copy-redirect"),
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: status.redirectUri));
              _snack("Redirect URL copied.");
            },
            child: const Text("Copy redirect URL"),
          ),
        ]),
        const SizedBox(height: 8),
        TextField(
          key: const Key("monzo-client-id"),
          controller: _clientId,
          autocorrect: false,
          enableSuggestions: false,
          decoration: const InputDecoration(
            labelText: "Client ID",
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          key: const Key("monzo-client-secret"),
          controller: _clientSecret,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          decoration: const InputDecoration(
            labelText: "Client secret",
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        FilledButton(
          key: const Key("monzo-save"),
          onPressed: _busy ? null : _saveCredentials,
          child: const Text("Save to Keychain"),
        ),
      ];

  List<Widget> _actions(MonzoStatus status) {
    final bool canConnect = !_busy &&
        (status.phase == MonzoPhase.readyToConnect ||
            status.phase == MonzoPhase.needsReconnect ||
            status.phase == MonzoPhase.waitingForLogin ||
            status.phase == MonzoPhase.waitingForApproval);
    final VoidCallback? connect = canConnect
        ? () => _run(() async {
              await _service.connect();
            })
        : null;
    return [
      if (status.phase == MonzoPhase.waitingForApproval) ...[
        FilledButton.icon(
          key: const Key("monzo-open-app"),
          onPressed: () async {
            if (!await _service.openMonzoApp()) {
              _snack("Open the Monzo app and approve Kerb there.");
            }
          },
          icon: const Icon(Icons.open_in_new_rounded),
          label: const Text("Open the Monzo app"),
        ),
        const SizedBox(height: 8),
        OutlinedButton(
          key: const Key("monzo-connect"),
          onPressed: connect,
          child: const Text("Log in again"),
        ),
      ] else if (status.phase != MonzoPhase.notSetUp && !status.isConnected)
        FilledButton.icon(
          key: const Key("monzo-connect"),
          onPressed: connect,
          icon: const Icon(Icons.link_rounded),
          label: Text(switch (status.phase) {
            MonzoPhase.needsReconnect => "Reconnect Monzo",
            MonzoPhase.waitingForLogin => "Get a new link",
            _ => "Connect Monzo",
          }),
        ),
      if (status.isConnected) ...[
        FilledButton.icon(
          key: const Key("monzo-sync"),
          onPressed: _busy || status.phase == MonzoPhase.syncing
              ? null
              : () => _run(() async {
                    await _service.syncNow();
                  }),
          icon: const Icon(Icons.sync_rounded),
          label: const Text("Sync now"),
        ),
        const SizedBox(height: 8),
        OutlinedButton(
          key: const Key("monzo-account"),
          onPressed: _busy ? null : _chooseAccount,
          child: const Text("Choose account"),
        ),
        const SizedBox(height: 8),
        // Kerb: Monzo only gives history older than 90 days in the 5 minutes
        // after you approve, so logging in again is the only way to re-pull
        // it. Keeps the client ID and secret.
        OutlinedButton(
          key: const Key("monzo-full-history"),
          onPressed: _busy
              ? null
              : () => _run(() async {
                    await _service.connect(fullHistory: true);
                  }),
          child: const Text("Re-import full history (log in again)"),
        ),
      ],
      if (status.phase != MonzoPhase.notSetUp) ...[
        const SizedBox(height: 8),
        TextButton(
          key: const Key("monzo-disconnect"),
          onPressed: _busy ? null : _disconnect,
          child: const Text("Disconnect and delete tokens"),
        ),
      ],
    ];
  }
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({required this.status});
  final MonzoStatus status;

  String get _headline => switch (status.phase) {
        MonzoPhase.notSetUp => "Not set up",
        MonzoPhase.readyToConnect => "Ready to connect",
        MonzoPhase.waitingForLogin =>
          "Waiting for the Monzo email link (open it on this phone)",
        MonzoPhase.waitingForApproval => "Approve Kerb in your Monzo app",
        MonzoPhase.syncing => "Syncing...",
        MonzoPhase.connected =>
          "Connected${status.accountLabel == null ? "" : " to ${status.accountLabel}"}",
        MonzoPhase.needsReconnect => "Needs reconnecting",
      };

  @override
  Widget build(BuildContext context) {
    final TextTheme text = Theme.of(context).textTheme;
    final MonzoBalance? b = status.balance;
    return Card(
      key: const Key("monzo-status"),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              if (status.phase == MonzoPhase.waitingForApproval ||
                  status.phase == MonzoPhase.syncing)
                const Padding(
                  padding: EdgeInsets.only(right: 8),
                  child: SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
              Expanded(child: Text(_headline, style: text.titleMedium)),
            ]),
            if (status.lastSyncAt != null)
              Text("Last sync: ${_formatTime(status.lastSyncAt!.toLocal())}"),
            if (status.importedCount > 0 || status.isConnected)
              Text("Imported: ${status.importedCount} transactions"),
            if (b != null)
              Text("Balance: ${_money(b.balancePence)}"
                  "${b.totalBalancePence != b.balancePence ? " (with pots ${_money(b.totalBalancePence)})" : ""}"),
            if (status.fullHistoryPartial)
              const Text(
                  "Some older payments are missing: Monzo only gives Kerb the "
                  "last 90 days, except in the 5 minutes after you approve it. "
                  "Re-import full history to get them."),
            if (status.message != null) ...[
              const SizedBox(height: 6),
              Text(status.message!, style: text.bodySmall),
            ],
          ],
        ),
      ),
    );
  }

  static String _two(int n) => n.toString().padLeft(2, "0");

  static String _formatTime(DateTime t) =>
      "${t.year}-${_two(t.month)}-${_two(t.day)} ${_two(t.hour)}:${_two(t.minute)}";

  static String _money(int pence) {
    final String sign = pence < 0 ? "-" : "";
    final int abs = pence.abs();
    return "$sign£${abs ~/ 100}.${_two(abs % 100)}";
  }
}

class _CredentialsSaved extends StatelessWidget {
  const _CredentialsSaved({required this.onChange});
  final VoidCallback onChange;

  @override
  Widget build(BuildContext context) {
    return Row(children: [
      const Icon(Icons.lock_rounded, size: 18),
      const SizedBox(width: 8),
      const Expanded(child: Text("Client ID and secret saved in the Keychain")),
      TextButton(
        key: const Key("monzo-change-credentials"),
        onPressed: onChange,
        child: const Text("Change"),
      ),
    ]);
  }
}

class _RedirectPicker extends StatelessWidget {
  const _RedirectPicker({required this.value, required this.onChanged});
  final String value;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text("Redirect URL (must match your Monzo client exactly)"),
        for (final String option in MonzoRedirect.options)
          RadioListTile<String>(
            dense: true,
            contentPadding: EdgeInsets.zero,
            value: option,
            groupValue: value,
            onChanged: onChanged == null ? null : (v) => onChanged!(v!),
            title: SelectableText(option),
            subtitle: Text(option == MonzoRedirect.appScheme
                ? "Default"
                : "Fallback page (needs GitHub Pages on the fork)"),
          ),
      ],
    );
  }
}

class _Explainer extends StatelessWidget {
  const _Explainer();

  @override
  Widget build(BuildContext context) {
    const List<String> points = [
      "Kerb only ever reads from Monzo. Its code makes no payments, pot "
          "transfers or changes to your account, and a test enforces that.",
      "Connecting: Monzo emails you a login link. Open it on this phone; it "
          "returns to Kerb. Then approve Kerb in the Monzo app.",
      "Keep Kerb open for the first few minutes: Monzo only allows the full "
          "history in the 5 minutes after you approve. After that, only the "
          "last 90 days.",
      "Monzo asks you to re-approve about every 90 days. Kerb will say when.",
      "Pot transfers and declined payments are not imported. Payments "
          "already logged by Apple Pay are matched, not counted twice.",
      "You can revoke access any time in the Monzo app or at "
          "developers.monzo.com.",
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text("How it works", style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 4),
        for (final String p in points)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text("•  $p"),
          ),
      ],
    );
  }
}
