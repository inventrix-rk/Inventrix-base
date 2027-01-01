import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:inventrix/app/router/route_paths.dart';
import 'package:inventrix/core/constants/app_constants.dart';
import 'package:inventrix/features/licensing/presentation/bloc/license_bloc.dart';
import 'package:license_core/license_core.dart';
import 'package:material_ui/material_ui.dart';

String _date(DateTime value) {
  final d = value.toLocal();
  return '${d.day.toString().padLeft(2, '0')}/'
      '${d.month.toString().padLeft(2, '0')}/${d.year}';
}

String _title(String name) => name[0].toUpperCase() + name.substring(1);

/// Licence status, activation, support, pricing and update verification.
class LicensingPage extends StatefulWidget {
  /// Creates the page.
  const LicensingPage({super.key});

  @override
  State<LicensingPage> createState() => _LicensingPageState();
}

class _LicensingPageState extends State<LicensingPage> {
  final _name = TextEditingController();
  final _contact = TextEditingController();
  LicenseType _plan = LicenseType.trial;

  @override
  void dispose() {
    _name.dispose();
    _contact.dispose();
    super.dispose();
  }

  Future<void> _pick(LicenseEvent Function(String path) event) async {
    final bloc = context.read<LicenseBloc>();
    final result = await FilePicker.pickFiles();
    final path = result.isEmpty ? null : result.single.path;
    if (path != null && !bloc.isClosed) {
      bloc.add(event(path));
    }
  }

  Future<void> _saveRequest() async {
    final messenger = ScaffoldMessenger.of(context);
    final service = context.read<LicenseBloc>().service;
    if (_name.text.trim().isEmpty) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Enter your name or business name.')),
      );
      return;
    }
    try {
      final text = await service.createRequest(
        plan: _plan,
        customerName: _name.text,
        customerContact: _contact.text,
      );
      final saved = await FilePicker.saveFile(
        dialogTitle: 'Save activation request',
        fileName: 'inventrix-activation-request.json',
        bytes: utf8.encode(text),
        type: FileType.custom,
        allowedExtensions: const ['json'],
      );
      if (saved != null) {
        messenger.showSnackBar(
          const SnackBar(
            content: Text('Saved. Send this file to RKInventrix.'),
          ),
        );
      }
    } on Object {
      messenger.showSnackBar(
        const SnackBar(content: Text('Could not create the request.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Licence')),
      body: BlocBuilder<LicenseBloc, LicenseScreenState>(
        builder: (context, state) {
          final service = context.read<LicenseBloc>().service;
          final status = state.evaluation;
          final license = status.license;
          final heading = Theme.of(context).textTheme.titleMedium;
          Widget row(String label, String value) => ListTile(
            dense: true,
            title: Text(label),
            subtitle: SelectableText(value),
          );
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (state.busy) const LinearProgressIndicator(),
              if (state.message != null)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(state.message!),
                  ),
                ),
              row('Status', switch (status.problem) {
                LicenseProblem.none => 'Active',
                LicenseProblem.notActivated => 'Not activated',
                LicenseProblem.expired =>
                  'Licence expired. Your data is safe and can be exported.',
                LicenseProblem.clockRolledBack =>
                  'The device date looks wrong. Correct it and reopen the app.',
                LicenseProblem.wrongDevice =>
                  'This licence belongs to another device key. Request a '
                      'replacement.',
                LicenseProblem.deviceUnavailable =>
                  'Secure key storage is unavailable. Restart the device.',
                _ => 'The installed licence is not valid.',
              }),
              if (license != null) ...[
                row('Licensed to', license.customerName),
                row('Licence ID', license.licenseId),
                row('Plan', _title(license.type.name)),
                row(
                  'Software licence valid',
                  license.expiresAt == null
                      ? 'Permanently'
                      : 'Until ${_date(license.expiresAt!)} '
                            '(${status.daysRemaining} days left)',
                ),
                row('Support and updates', switch (status.support) {
                  SupportStatus.none => 'Not purchased (optional)',
                  SupportStatus.active => 'Until ${_date(license.supportEnd!)}',
                  SupportStatus.expired =>
                    'Ended ${_date(license.supportEnd!)}. The app keeps '
                        'working.',
                }),
              ],
              row('Device', service.fingerprint ?? 'Unavailable'),
              row(
                'Key protection',
                (service.device?.hardwareBacked ?? false)
                    ? 'Secure hardware'
                    : 'Software (no secure hardware used)',
              ),
              row('App version', AppConstants.appVersion),
              if (!status.canWrite)
                Wrap(
                  spacing: 8,
                  children: [
                    OutlinedButton(
                      onPressed: () => context.go(RoutePaths.backup),
                      child: const Text('Back up data'),
                    ),
                    OutlinedButton(
                      onPressed: () => context.go(RoutePaths.data),
                      child: const Text('Export data'),
                    ),
                  ],
                ),
              const Divider(height: 32),
              Text('Activate, renew or move to this device', style: heading),
              const SizedBox(height: 8),
              const Text(
                '1. Save a request file.  2. Send it to RKInventrix by '
                'WhatsApp or email.  3. Import the licence file you receive. '
                'Moving from another device needs our approval.',
              ),
              TextField(
                controller: _name,
                decoration: const InputDecoration(
                  labelText: 'Name or business name',
                ),
              ),
              TextField(
                controller: _contact,
                decoration: const InputDecoration(
                  labelText: 'Phone or email (optional)',
                ),
              ),
              DropdownButtonFormField<LicenseType>(
                initialValue: _plan,
                decoration: const InputDecoration(labelText: 'Plan'),
                items: [
                  for (final type in LicenseType.values)
                    DropdownMenuItem(
                      value: type,
                      child: Text(_title(type.name)),
                    ),
                ],
                onChanged: (value) => _plan = value ?? _plan,
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: state.busy ? null : _saveRequest,
                child: const Text('Save activation request'),
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: state.busy
                    ? null
                    : () => _pick(LicenseFileImported.new),
                child: const Text('Import licence file'),
              ),
              const Divider(height: 32),
              Text('Prices (before GST)', style: heading),
              for (final price in planPrices)
                ListTile(
                  title: Text(
                    '${_title(price.type.name)}: '
                    '${formatRupees(price.licensePaise)} '
                    '(${price.licenseDuration})',
                  ),
                  subtitle: Text(
                    price.supportPaise == 0
                        ? 'All features. No payment details needed.'
                        : 'Optional support and updates '
                              '${formatRupees(price.supportPaise)} '
                              '(${price.supportDuration}). With support: '
                              '${formatRupees(price.subtotalPaise(withSupport: true))}. '
                              'Without: ${formatRupees(price.licensePaise)}.',
                  ),
                ),
              const Text('All plans include every feature, on one device.'),
              const Divider(height: 32),
              Text('Updates', style: heading),
              const Text(
                'Updates are never installed automatically. Check online, or '
                'verify files you downloaded from the RKInventrix website.',
              ),
              FilledButton.tonal(
                onPressed: () => context.go(RoutePaths.update),
                child: const Text('Check for updates'),
              ),
              const SizedBox(height: 8),
              if (state.release != null)
                row(
                  'Version ${state.release!.version} '
                  '(${_date(state.release!.releasedAt)})',
                  state.release!.notes,
                ),
              OutlinedButton(
                onPressed: state.busy
                    ? null
                    : () => _pick(UpdateManifestImported.new),
                child: const Text('Open release file'),
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: state.busy || state.release == null
                    ? null
                    : () => _pick(UpdatePackagePicked.new),
                child: const Text('Verify downloaded package'),
              ),
            ],
          );
        },
      ),
    );
  }
}
