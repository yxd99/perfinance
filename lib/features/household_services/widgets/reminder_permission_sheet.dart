import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:perfinance/core/theme/app_colors.dart';
import 'package:perfinance/features/household_services/service_reminders_provider.dart';
import 'package:perfinance/services/reminder_scheduler.dart';
import 'package:perfinance/services/reminder_settings_store.dart';

/// Explica los avisos y pide el permiso, una sola vez, tras guardar una fecha.
Future<void> offerReminders(BuildContext context, ProviderContainer container) async {
  try {
    final store = ReminderSettingsStore();
    if (await store.wasPrompted()) return;
    if (await container.read(reminderNotificationsProvider).isAllowed()) return;
    if (!context.mounted) return;
    await store.markPrompted();
    if (!context.mounted) return;
    final accepted = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => const _PermissionSheet(),
    );
    if (accepted == true) await requestReminderPermission(container);
  } catch (e, st) {
    container.read(reminderReportProvider)(e, st, 'reminders.offer');
  }
}

class _PermissionSheet extends StatelessWidget {
  const _PermissionSheet();

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = Theme.of(context).textTheme;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: c.accentSoft,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: ExcludeSemantics(
                  child: Icon(CupertinoIcons.bell, size: 30, color: c.accent),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'Que no se te pase la fecha',
              style: t.titleLarge?.copyWith(fontSize: 22, fontWeight: FontWeight.w700),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              'Te avisamos 3 días antes y el día límite de cada servicio. '
              'Funciona aunque no tengas conexión.',
              style: t.bodyLarge?.copyWith(fontSize: 15, color: c.textMuted),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Activar avisos'),
            ),
            const SizedBox(height: 4),
            TextButton(
              style: TextButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Ahora no'),
            ),
          ],
        ),
      ),
    );
  }
}
