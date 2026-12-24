import 'package:flutter/material.dart';
import 'package:pdf_craft/l10n/l10n.dart';
import 'package:pdf_craft/services/forms/autofill_profile.dart';
import 'package:pdf_craft/singletons/notification_service.dart';
import 'package:pdf_craft/theme/app_spacing.dart';
import 'package:pdf_craft/widgets/tool_pane.dart';

/// Edits the details used to fill forms in one tap.
class AutofillProfileView extends StatefulWidget {
  const AutofillProfileView({super.key});

  @override
  State<AutofillProfileView> createState() => _AutofillProfileViewState();
}

class _AutofillProfileViewState extends State<AutofillProfileView> {
  final _controllers = {for (final f in ProfileField.values) f: TextEditingController()};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    await AutofillProfile().load();
    if (!mounted) return;
    for (final e in AutofillProfile().values.entries) {
      _controllers[e.key]!.text = e.value;
    }
    setState(() => _loading = false);
  }

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    await AutofillProfile().save({for (final e in _controllers.entries) e.key: e.value.text});
    if (!mounted) return;
    NotificationService.showSnackbar(text: L10n.of(context).profileSaved, kind: SnackKind.success);
    Navigator.of(context).maybePop();
  }

  Future<void> _clear() async {
    await AutofillProfile().clear();
    for (final c in _controllers.values) {
      c.clear();
    }
    if (mounted) setState(() {});
  }

  String _label(AppLocalizations l, ProfileField f) => switch (f) {
        ProfileField.fullName => l.profileFullName,
        ProfileField.email => l.profileEmail,
        ProfileField.phone => l.profilePhone,
        ProfileField.dateOfBirth => l.profileDateOfBirth,
        ProfileField.address => l.profileAddress,
        ProfileField.city => l.profileCity,
        ProfileField.state => l.profileState,
        ProfileField.pinCode => l.profilePinCode,
      };

  TextInputType _keyboard(ProfileField f) => switch (f) {
        ProfileField.email => TextInputType.emailAddress,
        ProfileField.phone => TextInputType.phone,
        ProfileField.pinCode => TextInputType.number,
        ProfileField.address => TextInputType.streetAddress,
        ProfileField.dateOfBirth => TextInputType.datetime,
        _ => TextInputType.name,
      };

  Iterable<String>? _autofillHints(ProfileField f) => switch (f) {
        ProfileField.fullName => const [AutofillHints.name],
        ProfileField.email => const [AutofillHints.email],
        ProfileField.phone => const [AutofillHints.telephoneNumber],
        ProfileField.dateOfBirth => const [AutofillHints.birthday],
        ProfileField.address => const [AutofillHints.streetAddressLine1],
        ProfileField.city => const [AutofillHints.addressCity],
        ProfileField.state => const [AutofillHints.addressState],
        ProfileField.pinCode => const [AutofillHints.postalCode],
      };

  @override
  Widget build(BuildContext context) {
    final l = L10n.of(context);
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(l.profileTitle),
        actions: [
          TextButton(onPressed: _loading ? null : _clear, child: Text(l.clear)),
        ],
      ),
      body: ToolPane(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : AutofillGroup(
                child: ListView(padding: AppSpacing.screenPadding, children: [
                  Text(l.profileExplainer,
                      style: theme.textTheme.bodySmall
                          ?.copyWith(color: theme.colorScheme.onSurfaceVariant, height: 1.4)),
                  const SizedBox(height: 16),
                  for (final f in ProfileField.values)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: TextField(
                        controller: _controllers[f],
                        keyboardType: _keyboard(f),
                        autofillHints: _autofillHints(f),
                        textInputAction: f == ProfileField.values.last
                            ? TextInputAction.done
                            : TextInputAction.next,
                        maxLines: f == ProfileField.address ? 3 : 1,
                        minLines: 1,
                        decoration: InputDecoration(
                          labelText: _label(l, f),
                          hintText: f == ProfileField.dateOfBirth ? 'dd/mm/yyyy' : null,
                          border: const OutlineInputBorder(),
                        ),
                      ),
                    ),
                  const SizedBox(height: 8),
                  FilledButton(onPressed: _save, child: Text(l.actionSave)),
                ]),
              ),
      ),
    );
  }
}
