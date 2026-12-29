import '../view_models/theme_view_model.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../view_models/session_view_model.dart';
import 'station_sheet.dart';

class PairingPage extends StatefulWidget {
  const PairingPage({super.key, required this.theme, required this.model});
  final SessionViewModel model;
  final ThemeViewModel theme;
  @override
  State<PairingPage> createState() => _PairingState();
}

class _PairingState extends State<PairingPage> {
  final email = TextEditingController(),
      password = TextEditingController(),
      code = TextEditingController();
  @override
  void dispose() {
    email.dispose();
    password.dispose();
    code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final model = widget.model;
    final login = model.screen == SessionScreen.login;
    final done = model.screen == SessionScreen.linked;
    final busy = model.busy, error = model.error, selected = model.replacement;
    void submit() {
      FocusScope.of(context).unfocus();
      if (login) {
        model.signIn(email.text, password.text);
      } else if (done) {
        model.openDashboard();
      } else {
        model.pair(code.text);
      }
    }

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Mini Meteo',
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.primary,
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: widget.theme.dark
                            ? 'Use light mode'
                            : 'Use dark mode',
                        onPressed: () =>
                            widget.theme.setDark(!widget.theme.dark),
                        icon: Icon(
                          widget.theme.dark
                              ? Icons.light_mode_outlined
                              : Icons.dark_mode_outlined,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 32),
                  Text(
                    done
                        ? 'Station linked'
                        : login
                        ? 'Sign in'
                        : 'Pair station',
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                  const SizedBox(height: 20),
                  if (!model.configured)
                    const Text(
                      'Build with your local cloud.json to enable pairing.',
                    )
                  else if (done)
                    const Text(
                      'Wait for the station to confirm pairing before resetting it. The first upload follows automatically.',
                    )
                  else ...[
                    if (login) ...[
                      TextField(
                        controller: email,
                        enabled: !busy,
                        keyboardType: TextInputType.emailAddress,
                        textInputAction: TextInputAction.next,
                        decoration: const InputDecoration(labelText: 'Email'),
                      ),
                      const SizedBox(height: 16),
                      TextField(
                        controller: password,
                        enabled: !busy,
                        obscureText: true,
                        autocorrect: false,
                        enableSuggestions: false,
                        decoration: const InputDecoration(
                          labelText: 'Password',
                        ),
                        onSubmitted: (_) => submit(),
                      ),
                    ] else ...[
                      InkWell(
                        onTap: busy
                            ? null
                            : () async {
                                FocusScope.of(context).unfocus();
                                final id = await chooseStation(
                                  context,
                                  widget.theme,
                                  model.devices,
                                  selected,
                                  pairing: true,
                                );
                                if (mounted && id != null) {
                                  model.selectReplacement(id);
                                }
                              },
                        child: InputDecorator(
                          decoration: InputDecoration(
                            labelText: 'Station',
                            enabled: !busy,
                            suffixIcon: const Icon(Icons.arrow_drop_down),
                          ),
                          child: Text(
                            selected.isEmpty
                                ? 'Add a new station'
                                : '${model.devices[selected]} · ${selected.substring(0, 6)}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      if (selected.isNotEmpty)
                        const Text(
                          'Pairing replaces this station’s previous pairing and keeps its history.',
                        ),
                      const SizedBox(height: 20),
                      TextField(
                        controller: code,
                        onSubmitted: (_) => submit(),
                        enabled: !busy,
                        autocorrect: false,
                        textCapitalization: TextCapitalization.characters,
                        inputFormatters: [
                          FilteringTextInputFormatter.allow(
                            RegExp('[A-Fa-f0-9]'),
                          ),
                          LengthLimitingTextInputFormatter(10),
                        ],
                        style: const TextStyle(fontSize: 24, letterSpacing: 3),
                        decoration: const InputDecoration(
                          labelText: 'Code on display',
                          helperText: 'An internet connection is required.',
                        ),
                      ),
                    ],
                    if (error != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 14),
                        child: Text(
                          error,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                    const SizedBox(height: 24),
                    FilledButton(
                      onPressed: busy ? null : submit,
                      child: Text(
                        busy
                            ? 'Please wait…'
                            : login
                            ? 'Continue'
                            : 'Pair station',
                      ),
                    ),
                  ],
                  if (done) ...[
                    if (error != null) Text(error),
                    FilledButton(
                      onPressed: busy ? null : submit,
                      child: const Text('Open dashboard'),
                    ),
                  ],
                  if (!login && !done && model.devices.isNotEmpty)
                    TextButton(
                      onPressed: busy ? null : model.cancelPairing,
                      child: const Text('Cancel'),
                    ),
                  if (!login)
                    TextButton(
                      onPressed: busy ? null : model.signOut,
                      child: const Text('Sign out'),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
