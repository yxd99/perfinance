import 'package:flutter_test/flutter_test.dart';
import 'package:perfinance/data/repositories/household_service_repository.dart';

import '../helpers/db_helper.dart';

void main() {
  test('ensureBasics dice si agregó algo, para saber si hay que subir', () async {
    final db = await openTestDatabase();
    addTearDown(db.close);
    final repo = HouseholdServiceRepository(null, dbOverride: db);

    expect(await repo.ensureBasics('u'), isTrue);
    expect(await repo.ensureBasics('u'), isFalse);

    // Uno eliminado sigue siendo una fila: no vuelve ni cuenta como agregado.
    await repo.delete(basicServiceId('u', 'agua'));
    expect(await repo.ensureBasics('u'), isFalse);
    expect((await repo.getAll('u')).length, basicHouseholdServices.length - 1);
  });
}
