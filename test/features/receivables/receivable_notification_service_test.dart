import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:perfinance/features/receivables/receivable_notification_service.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// ── Minimal fake Supabase client ─────────────────────────────────────────────

class _FakeFunctions extends FunctionsClient {
  _FakeFunctions() : super('', {});

  String? lastInvokedFunction;
  Object? lastBody;
  bool shouldThrow = false;
  int throwStatus = 500;
  Map<String, dynamic>? throwDetails;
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
    lastInvokedFunction = functionName;
    lastBody = body;
    if (shouldThrow) {
      throw FunctionException(
        status: throwStatus,
        details: throwDetails,
      );
    }
    return FunctionResponse(data: responseData, status: 200);
  }
}

class _FakeAuth extends GoTrueClient {
  _FakeAuth() : super(url: 'http://localhost', headers: {});

  @override
  Session? get currentSession => _FakeSession();
}

class _FakeSession implements Session {
  @override
  String get accessToken => 'fake-token';
  @override
  bool get isExpired => false;
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

class _FakeSupabaseClient implements SupabaseClient {
  _FakeSupabaseClient({required this.functions, required this.auth});

  @override
  final _FakeFunctions functions;
  @override
  final _FakeAuth auth;

  @override
  dynamic noSuchMethod(Invocation i) => null;
}

// ── Tests ─────────────────────────────────────────────────────────────────────

void main() {
  late _FakeFunctions fakeFunctions;
  late ReceivableNotificationService service;

  ReceivableNotificationPayload payload({
    ReceivableNotificationEvent event = ReceivableNotificationEvent.created,
    String recipientEmail = 'debtor@example.com',
    String creditorEmail = 'creditor@example.com',
    bool synced = true,
    String? paymentId,
    double? paymentAmount,
    DateTime? paymentDate,
    bool isRegistered = false,
    String? description,
  }) =>
      ReceivableNotificationPayload(
        event: event,
        recipientEmail: recipientEmail,
        creditorEmail: creditorEmail,
        receivableId: 'receivable-1',
        debtorName: 'Juan Pérez',
        description: description,
        totalAmount: 400000,
        remainingBalance: 300000,
        synced: synced,
        paymentId: paymentId,
        paymentAmount: paymentAmount,
        paymentDate: paymentDate,
        isRegistered: isRegistered,
      );

  setUp(() {
    fakeFunctions = _FakeFunctions();
    final fakeClient = _FakeSupabaseClient(
      functions: fakeFunctions,
      auth: _FakeAuth(),
    );
    service = ReceivableNotificationService(
      fakeClient as SupabaseClient,
      isConfiguredOverride: true,
    );
  });

  group('notify no-op', () {
    test('does nothing when recipientEmail is empty', () async {
      await service.notify(payload(recipientEmail: ''));
      expect(fakeFunctions.lastInvokedFunction, isNull);
    });

    test('does nothing when recipientEmail is whitespace', () async {
      await service.notify(payload(recipientEmail: '   '));
      expect(fakeFunctions.lastInvokedFunction, isNull);
    });
  });

  Map<String, dynamic> sentBody() => fakeFunctions.lastBody! as Map<String, dynamic>;

  group('notify invokes correct function', () {
    test('calls send-receivable-notification', () async {
      await service.notify(payload());
      expect(fakeFunctions.lastInvokedFunction, 'send-receivable-notification');
    });
  });

  group('description', () {
    test('sends trimmed description when present', () async {
      await service.notify(payload(description: '  Préstamo para el carro  '));
      expect(sentBody()['description'], 'Préstamo para el carro');
    });

    test('omits description when null or blank', () async {
      await service.notify(payload(description: '   '));
      expect(sentBody().containsKey('description'), isFalse);
      await service.notify(payload());
      expect(sentBody().containsKey('description'), isFalse);
    });
  });

  group('notify payload: created event', () {
    test('sends event=created', () async {
      await service.notify(payload(event: ReceivableNotificationEvent.created));
      expect(sentBody()['event'], 'created');
    });

    test('includes recipientEmail, debtorName, totalAmount, remainingBalance', () async {
      await service.notify(payload());
      final body = sentBody();
      expect(body['apiVersion'], 2);
      expect(body['receivableId'], 'receivable-1');
      expect(body['recipientEmail'], 'debtor@example.com');
      expect(body['debtorName'], 'Juan Pérez');
      expect(body['totalAmount'], 400000);
      expect(body['remainingBalance'], 300000);
    });

    test('does not include paymentAmount when null', () async {
      await service.notify(payload());
      expect(sentBody().containsKey('paymentAmount'), isFalse);
    });
  });

  group('sync state', () {
    test('sends whether the debt is already in the cloud', () async {
      await service.notify(payload());
      expect(sentBody()['synced'], isTrue);
      await service.notify(payload(synced: false));
      expect(sentBody()['synced'], isFalse);
    });

    test('sends paymentId only for payment events', () async {
      await service.notify(payload());
      expect(sentBody().containsKey('paymentId'), isFalse);
      await service.notify(payload(event: ReceivableNotificationEvent.paymentDeleted, paymentId: 'payment-1'));
      expect(sentBody()['paymentId'], 'payment-1');
    });
  });

  group('notify payload: payment events', () {
    test('sends event=payment_recorded with amount and date', () async {
      final date = DateTime(2026, 6, 4);
      await service.notify(payload(
        event: ReceivableNotificationEvent.paymentRecorded,
        paymentAmount: 100000,
        paymentDate: date,
      ));
      final body = sentBody();
      expect(body['event'], 'payment_recorded');
      expect(body['paymentAmount'], 100000);
      expect(body.containsKey('paymentDate'), isTrue);
    });

    test('sends event=payment_edited', () async {
      await service.notify(payload(
        event: ReceivableNotificationEvent.paymentEdited,
        paymentAmount: 150000,
        paymentDate: DateTime(2026, 5, 1),
      ));
      expect(sentBody()['event'], 'payment_edited');
    });

    test('sends event=payment_deleted', () async {
      await service.notify(payload(
        event: ReceivableNotificationEvent.paymentDeleted,
        paymentAmount: 50000,
        paymentDate: DateTime(2026, 4, 15),
      ));
      expect(sentBody()['event'], 'payment_deleted');
    });
  });

  group('notify error handling', () {
    test('throws when function raises FunctionException', () async {
      fakeFunctions.shouldThrow = true;
      fakeFunctions.throwStatus = 500;
      fakeFunctions.throwDetails = {'error': 'Internal error'};

      await expectLater(
        () => service.notify(payload()),
        throwsException,
      );
    });
  });

  group('recipient allowlist', () {
    test('returns sent when the function sent the email', () async {
      expect(await service.notify(payload()), NotificationResult.sent);
    });

    test('returns pendingApproval without throwing when the recipient is not approved', () async {
      fakeFunctions.responseData = {'ok': true, 'sent': false, 'status': 'pending_approval'};
      expect(await service.notify(payload()), NotificationResult.pendingApproval);
    });

    test('returns pendingSync when the server is still waiting for the data', () async {
      fakeFunctions.responseData = {'ok': true, 'sent': false, 'status': 'pending_sync'};
      expect(await service.notify(payload()), NotificationResult.pendingSync);
    });

    test('notificationNotice tells the user what happened with the email', () {
      expect(notificationNotice(NotificationResult.sent, 'ana@gmail.com'), 'Le avisamos a ana@gmail.com.');
      expect(
        notificationNotice(NotificationResult.pendingApproval, 'ana@gmail.com'),
        'El aviso a ana@gmail.com quedó pendiente de aprobación.',
      );
      expect(
        notificationNotice(NotificationResult.quotaExceeded, 'ana@gmail.com'),
        'Llegaste al límite de correos de este mes; no le enviamos el aviso a ana@gmail.com.',
      );
      expect(
        notificationNotice(NotificationResult.pendingSync, 'ana@gmail.com'),
        'El aviso a ana@gmail.com saldrá cuando se sincronicen tus datos.',
      );
      expect(notificationNotice(NotificationResult.skipped, 'ana@gmail.com'), isNull);
    });

    test('returns quotaExceeded without throwing when the monthly email limit is reached', () async {
      fakeFunctions.responseData = {'ok': true, 'sent': false, 'status': 'quota_exceeded'};
      expect(await service.notify(payload()), NotificationResult.quotaExceeded);
    });

    test('skips invalid emails without calling the function', () async {
      expect(await service.notify(payload(recipientEmail: 'juan@gmail')), NotificationResult.skipped);
      expect(fakeFunctions.lastInvokedFunction, isNull);
    });
  });

  group('creditorEmail in payload (spec S5)', () {
    test('registered debtor notification contains creditorEmail in payload', () async {
      await service.notify(payload(
        isRegistered: true,
        creditorEmail: 'acreedor@example.com',
      ));
      final body = sentBody();
      expect(body['creditorEmail'], 'acreedor@example.com');
    });

    test('registered debtor email body states debt visible in app', () async {
      await service.notify(payload(
        isRegistered: true,
        creditorEmail: 'acreedor@example.com',
      ));
      final body = sentBody();
      expect(body['isRegistered'], isTrue);
    });

    test('unregistered debtor notification follows existing template without app-visibility claim', () async {
      await service.notify(payload(
        isRegistered: false,
        creditorEmail: 'acreedor@example.com',
      ));
      final body = sentBody();
      // creditorEmail still present
      expect(body['creditorEmail'], 'acreedor@example.com');
      // but isRegistered is false or absent
      expect(body['isRegistered'], isFalse);
    });

    test('any notification payload always contains creditorEmail field', () async {
      await service.notify(payload(creditorEmail: 'cualquier@acreedor.com'));
      expect(sentBody().containsKey('creditorEmail'), isTrue);
    });
  });
}
