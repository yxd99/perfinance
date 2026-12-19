import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:perfinance/features/expenses/expense_date_filter.dart';
import 'package:perfinance/features/expenses/expense_export_service.dart';
import 'package:perfinance/features/expenses/expense_export_window.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _FakeFunctions extends FunctionsClient {
  _FakeFunctions() : super('', {});

  Object? lastBody;
  Map<String, dynamic> responseData = {'ok': true};

  @override
  Future<FunctionResponse> invoke(
    String functionName, {
    Map<String, String>? headers,
    Object? body,
    Iterable<http.MultipartFile>? files,
    Map<String, dynamic>? queryParameters,
    HttpMethod method = HttpMethod.post,
    String? region,
    Future<void>? abortSignal,
  }) async {
    lastBody = body;
    return FunctionResponse(data: responseData, status: 200);
  }
}

class _FakeSession implements Session {
  @override
  String get accessToken => 'fake-token';
  @override
  bool get isExpired => false;
  @override
  User get user => const User(
        id: 'user-1',
        appMetadata: {},
        userMetadata: {},
        aud: 'authenticated',
        email: 'ana@example.com',
        createdAt: '2026-01-01T00:00:00Z',
      );
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

class _FakeAuth extends GoTrueClient {
  _FakeAuth() : super(url: 'http://localhost', headers: {});

  @override
  Session? get currentSession => _FakeSession();
}

class _FakeClient implements SupabaseClient {
  _FakeClient(this.functions);

  @override
  final _FakeFunctions functions;
  @override
  final GoTrueClient auth = _FakeAuth();
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

void main() {
  late _FakeFunctions functions;
  late ExpenseExportService service;
  final window = ExpenseExportWindow.fromFilter(
    ExpenseDateFilter.custom(DateTimeRange(start: DateTime(2026, 12, 1), end: DateTime(2026, 12, 19))),
  );

  setUp(() {
    functions = _FakeFunctions();
    service = ExpenseExportService(_FakeClient(functions), isConfiguredOverride: true);
  });

  test('asks for version 2 and reports the file as sent', () async {
    expect(await service.sendExpenseExportEmail(window), ExpenseExportResult.sent);
    expect((functions.lastBody! as Map)['apiVersion'], 2);
  });

  test('reports a held export as pending instead of sent', () async {
    functions.responseData = {'ok': true, 'sent': false, 'status': 'pending_approval'};
    expect(await service.sendExpenseExportEmail(window), ExpenseExportResult.pendingApproval);
  });
}
