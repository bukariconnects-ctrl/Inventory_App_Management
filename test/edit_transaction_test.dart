import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:inventory_stock_app/core/database/database_exceptions.dart';
import 'package:inventory_stock_app/core/database/database_helper.dart';
import 'package:inventory_stock_app/core/database/database_tables.dart';
import 'package:inventory_stock_app/features/inventory/data/inventory_repository.dart';
import 'package:inventory_stock_app/features/transactions/data/models/transaction_model.dart';
import 'package:inventory_stock_app/features/transactions/data/transaction_repository.dart';
import 'package:inventory_stock_app/features/transactions/presentation/providers/transaction_provider.dart';

void main() {
  late DatabaseHelper helper;
  late InventoryRepository inventoryRepository;
  late TransactionRepository transactionRepository;
  late int warehouseId;
  late int itemId;

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    helper = DatabaseHelper.instance;
    await helper.resetForTesting();
    helper.overrideDatabase(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );

    final Database db = await helper.database;
    final List<Map<String, Object?>> items = await db.query(
      DatabaseTables.items,
    );
    final List<Map<String, Object?>> warehouses = await db.query(
      DatabaseTables.warehouses,
    );
    itemId = items.single['id']! as int;
    warehouseId = warehouses.single['id']! as int;

    inventoryRepository = InventoryRepository(databaseHelper: helper);
    transactionRepository = TransactionRepository(databaseHelper: helper);
  });

  tearDown(() async {
    await helper.close();
  });

  Future<int> balance() => inventoryRepository.currentQuantity(
    warehouseId: warehouseId,
    itemId: itemId,
  );

  Future<void> inbound(int quantity) async {
    await transactionRepository.createInbound(
      warehouseId: warehouseId,
      itemId: itemId,
      quantity: quantity,
      partyName: 'مصنع رواء',
    );
  }

  // ---------------------------------------------------------------------------
  // 1) تعديل سند الاستلام
  // ---------------------------------------------------------------------------

  test('تعديل كمية سند الاستلام يزيد وينقص الرصيد بالفارق فقط', () async {
    final TransactionModel created = await transactionRepository.createInbound(
      warehouseId: warehouseId,
      itemId: itemId,
      quantity: 100,
      partyName: 'مصنع رواء',
    );
    expect(await balance(), 100);

    final TransactionModel increased = await transactionRepository
        .updateTransaction(transactionId: created.id!, newQuantity: 150);
    expect(increased.quantity, 150);
    expect(await balance(), 150);

    final TransactionModel decreased = await transactionRepository
        .updateTransaction(transactionId: created.id!, newQuantity: 40);
    expect(decreased.quantity, 40);
    expect(await balance(), 40);

    final TransactionModel stored =
        (await transactionRepository.listTransactions(
          warehouseId: warehouseId,
        )).single;
    expect(stored.quantity, 40);
    expect(stored.voucherNumber, created.voucherNumber);
  });

  test('تعديل استلام لكمية تُخرج الرصيد سالبًا يُرفض دون أي تغيير', () async {
    await inbound(30);
    final TransactionModel second = await transactionRepository.createInbound(
      warehouseId: warehouseId,
      itemId: itemId,
      quantity: 50,
      partyName: 'مصنع رواء',
    );
    // صرف 60 يترك 20 كرتونًا فقط في المخزن.
    await transactionRepository.createOutbound(
      warehouseId: warehouseId,
      itemId: itemId,
      quantity: 60,
      partyName: 'المندوب أحمد',
    );
    expect(await balance(), 20);

    await expectLater(
      transactionRepository.updateTransaction(
        transactionId: second.id!,
        newQuantity: 10,
      ),
      throwsA(isA<InsufficientStockException>()),
    );

    expect(await balance(), 20);
    final TransactionModel stored =
        (await transactionRepository.listTransactions(
          warehouseId: warehouseId,
        )).firstWhere((TransactionModel t) => t.id == second.id);
    expect(stored.quantity, 50);
  });

  // ---------------------------------------------------------------------------
  // 2) تعديل سند الصرف
  // ---------------------------------------------------------------------------

  test('تعديل كمية سند الصرف يضبط الرصيد ويمنع تجاوز المتاح', () async {
    await inbound(200);
    final TransactionModel outbound = await transactionRepository
        .createOutbound(
          warehouseId: warehouseId,
          itemId: itemId,
          quantity: 120,
          partyName: 'المندوب أحمد',
          orderReference: 'ORD-1',
        );
    expect(await balance(), 80);

    await transactionRepository.updateTransaction(
      transactionId: outbound.id!,
      newQuantity: 200,
    );
    expect(await balance(), 0);

    await expectLater(
      transactionRepository.updateTransaction(
        transactionId: outbound.id!,
        newQuantity: 201,
      ),
      throwsA(isA<InsufficientStockException>()),
    );
    expect(await balance(), 0);

    final TransactionModel stored =
        (await transactionRepository.listTransactions(
          warehouseId: warehouseId,
        )).firstWhere(
          (TransactionModel t) =>
              t.transactionType == TransactionTypes.outbound,
        );
    expect(stored.quantity, 200);
  });

  test('تخفيض كمية سند الصرف يرجع الفارق إلى المخزن', () async {
    await inbound(100);
    final TransactionModel outbound = await transactionRepository
        .createOutbound(
          warehouseId: warehouseId,
          itemId: itemId,
          quantity: 70,
          partyName: 'المندوب سعيد',
        );
    expect(await balance(), 30);

    await transactionRepository.updateTransaction(
      transactionId: outbound.id!,
      newQuantity: 20,
    );
    expect(await balance(), 80);
  });

  // ---------------------------------------------------------------------------
  // 3) تعديل البيانات دون مساس بالرصيد
  // ---------------------------------------------------------------------------

  test(
    'تعديل المندوب وأمر الصرف واللوحة والملاحظات دون تغيير الرصيد',
    () async {
      await inbound(100);
      final TransactionModel outbound = await transactionRepository
          .createOutbound(
            warehouseId: warehouseId,
            itemId: itemId,
            quantity: 50,
            partyName: 'المندوب القديم',
            orderReference: 'ORD-OLD',
          );
      expect(await balance(), 50);

      final TransactionModel updated = await transactionRepository
          .updateTransaction(
            transactionId: outbound.id!,
            newQuantity: 50,
            partyName: 'المندوب الجديد',
            orderReference: 'ORD-NEW',
            vehicleNumber: '1234-صنعاء',
            notes: 'تصحيح اسم المندوب',
          );

      expect(await balance(), 50);
      expect(updated.partyName, 'المندوب الجديد');
      expect(updated.orderReference, 'ORD-NEW');
      expect(updated.vehicleNumber, '1234-صنعاء');
      expect(updated.notes, 'تصحيح اسم المندوب');

      final TransactionModel stored =
          (await transactionRepository.listTransactions(
            warehouseId: warehouseId,
          )).firstWhere(
            (TransactionModel t) =>
                t.transactionType == TransactionTypes.outbound,
          );
      expect(stored.partyName, 'المندوب الجديد');
      expect(stored.orderReference, 'ORD-NEW');
      expect(stored.quantity, 50);
    },
  );

  test('سند بانتظار الاعتماد لا يُعدَّل ولا يؤثر على الرصيد', () async {
    final TransactionModel pending = await transactionRepository
        .createPendingMarketReplacement(
          warehouseId: warehouseId,
          itemId: itemId,
          quantity: 10,
          partyName: 'المندوب أحمد',
          orderReference: 'ORD-PEND',
          reason: 'بدل تالف',
        );

    await expectLater(
      transactionRepository.updateTransaction(
        transactionId: pending.id!,
        newQuantity: 12,
      ),
      throwsA(isA<ArgumentError>()),
    );
    expect(await balance(), 0);
  });

  test('TransactionProvider يعرض رسالة عربية عند نقص الرصيد', () async {
    await inbound(50);
    final TransactionModel outbound = await transactionRepository
        .createOutbound(
          warehouseId: warehouseId,
          itemId: itemId,
          quantity: 40,
          partyName: 'المندوب أحمد',
        );
    final TransactionProvider provider = TransactionProvider(
      repository: transactionRepository,
    );

    final TransactionModel? blocked = await provider.updateTransactionDetails(
      transactionId: outbound.id!,
      newQuantity: 60,
    );
    expect(blocked, isNull);
    expect(provider.errorMessage, contains('رصيد المخزن لا يكفي'));
    expect(provider.isSubmitting, isFalse);
    expect(await balance(), 10);

    final int revisionBefore = provider.dataRevision;
    final TransactionModel? saved = await provider.updateTransactionDetails(
      transactionId: outbound.id!,
      newQuantity: 10,
      partyName: 'المندوب سعيد',
    );
    expect(saved, isNotNull);
    expect(provider.errorMessage, isNull);
    expect(provider.dataRevision, revisionBefore + 1);
    expect(await balance(), 40);

    provider.dispose();
  });
}
