import 'package:flutter/material.dart';
import 'package:pdf_craft/l10n/l10n.dart';
import 'package:pdf_craft/models/fillable_field.dart';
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
    final saved =
        await AutofillProfile().save({for (final e in _controllers.entries) e.key: e.value.text});
    if (!mounted) return;
    final l = L10n.of(context);
    if (!saved) {
      NotificationService.showSnackbar(text: l.profileSaveFailed, kind: SnackKind.error);
      return;
    }
    NotificationService.showSnackbar(text: l.profileSaved, kind: SnackKind.success);
    Navigator.of(context).maybePop();
  }

  Future<void> _clear() async {
    final l = L10n.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l.profileClearTitle),
        content: Text(l.profileClearBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l.cancel)),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(l.clear)),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    if (!await AutofillProfile().clear()) {
      if (mounted) NotificationService.showSnackbar(text: l.profileSaveFailed, kind: SnackKind.error);
      return;
    }
    for (final c in _controllers.values) {
      c.clear();
    }
    if (mounted) setState(() {});
  }

  /// Birth date from a picker, stored as dd/mm/yyyy: free text in any other shape could never be
  /// put into a form's date field.
  Future<void> _pickBirthDate() async {
    final controller = _controllers[ProfileField.dateOfBirth]!;
    final now = DateTime.now();
    final current = DateMask.parse(controller.text, _dateMask);
    final picked = await showDatePicker(
      context: context,
      initialDate: current ?? DateTime(now.year - 25),
      firstDate: DateTime(1900),
      lastDate: now,
      initialEntryMode: DatePickerEntryMode.input,
    );
    if (picked != null) controller.text = DateMask.format(picked, _dateMask);
  }

  static const _dateMask = 'dd/mm/yyyy';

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
        showAd: false,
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
                        readOnly: f == ProfileField.dateOfBirth,
                        onTap: f == ProfileField.dateOfBirth ? _pickBirthDate : null,
                        keyboardType: _keyboard(f),
                        autofillHints: _autofillHints(f),
                        textInputAction: f == ProfileField.values.last
                            ? TextInputAction.done
                            : TextInputAction.next,
                        maxLines: f == ProfileField.address ? 3 : 1,
                        minLines: 1,
                        decoration: InputDecoration(
                          labelText: _label(l, f),
                          hintText: f == ProfileField.dateOfBirth ? _dateMask : null,
                          suffixIcon: f == ProfileField.dateOfBirth
                              ? const Icon(Icons.calendar_today_outlined)
                              : null,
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
