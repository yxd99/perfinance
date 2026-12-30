import 'package:perfinance/features/household_services/service_reminders.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Ajustes de recordatorios de este teléfono; nunca se sincronizan.
class ReminderSettingsStore {
  static const _daysBefore = 'reminders.days_before';
  static const _onDueDate = 'reminders.on_due_date';
  static const _whenOverdue = 'reminders.when_overdue';
  static const _hour = 'reminders.hour';
  static const _minute = 'reminders.minute';
  static const _validateCharges = 'reminders.validate_charges';
  static const _showAmount = 'reminders.show_amount';
  static const _prompted = 'reminders.prompted';
  static const _permissionRequested = 'reminders.permission_requested';

  Future<ReminderSettings> load() async {
    final p = await SharedPreferences.getInstance();
    const d = ReminderSettings();
    return ReminderSettings(
      daysBefore: p.getInt(_daysBefore) ?? d.daysBefore,
      onDueDate: p.getBool(_onDueDate) ?? d.onDueDate,
      whenOverdue: p.getBool(_whenOverdue) ?? d.whenOverdue,
      hour: p.getInt(_hour) ?? d.hour,
      minute: p.getInt(_minute) ?? d.minute,
      validateCharges: p.getBool(_validateCharges) ?? d.validateCharges,
      showAmount: p.getBool(_showAmount) ?? d.showAmount,
    );
  }

  Future<void> save(ReminderSettings s) async {
    final p = await SharedPreferences.getInstance();
    await p.setInt(_daysBefore, s.daysBefore);
    await p.setBool(_onDueDate, s.onDueDate);
    await p.setBool(_whenOverdue, s.whenOverdue);
    await p.setInt(_hour, s.hour);
    await p.setInt(_minute, s.minute);
    await p.setBool(_validateCharges, s.validateCharges);
    await p.setBool(_showAmount, s.showAmount);
  }

  /// Si ya se mostró la hoja que explica los avisos.
  Future<bool> wasPrompted() => _flag(_prompted);
  Future<void> markPrompted() => _set(_prompted);

  /// Si ya salió el diálogo del sistema; no vuelve a salir tras negarlo.
  Future<bool> wasPermissionRequested() => _flag(_permissionRequested);
  Future<void> markPermissionRequested() => _set(_permissionRequested);

  Future<bool> _flag(String key) async =>
      (await SharedPreferences.getInstance()).getBool(key) ?? false;

  Future<void> _set(String key) async =>
      (await SharedPreferences.getInstance()).setBool(key, true);
}
