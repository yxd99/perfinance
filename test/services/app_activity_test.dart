import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:perfinance/services/app_activity.dart';

void main() {
  Future<int> sends({bool session = true, bool online = true, Future<void> Function()? send}) async {
    var count = 0;
    await recordAppActivity(
      hasSession: () => session,
      isOnline: () async => online,
      send: () {
        count++;
        return send?.call() ?? Future.value();
      },
      timeout: const Duration(milliseconds: 20),
    );
    return count;
  }

  test('records activity with a session and connection', () async {
    expect(await sends(), 1);
  });

  test('does nothing without a session or offline', () async {
    expect(await sends(session: false), 0);
    expect(await sends(online: false), 0);
  });

  test('a server error or a hung request never reaches the app', () async {
    expect(await sends(send: () => Future.error(Exception('boom'))), 1);
    expect(await sends(send: () => Completer<void>().future), 1);
  });
}
