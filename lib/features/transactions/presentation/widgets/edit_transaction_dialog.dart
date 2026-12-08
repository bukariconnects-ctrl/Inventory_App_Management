import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../../core/constants/app_constants.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/utils/app_formatters.dart';
import '../../../inventory/data/models/item_model.dart';
import '../../../stakeholders/data/models/stakeholder_model.dart';
import '../../../stakeholders/presentation/providers/stakeholder_provider.dart';
import '../../../stakeholders/presentation/widgets/add_edit_stakeholder_dialog.dart';
import '../../data/models/transaction_model.dart';
import '../providers/transaction_provider.dart';

/// نافذة تعديل سند منفّذ (كمية وبيانات) مع فحص لحظي لرصيد المخزن.
///
/// تُعيد `true` عند الحفظ بنجاح ليحدّث شاشة السجل فورًا.
class EditTransactionDialog extends StatefulWidget {
  const EditTransactionDialog({
    super.key,
    required this.transaction,
    required this.availableStock,
    this.item,
  });

  /// السند الجاري تعديله.
  final TransactionModel transaction;

  /// رصيد المخزن الحالي بالكراتين (بعد خصم/إضافة هذا السند).
  final int availableStock;

  /// الصنف الأساسي لعرض عدد العبوات.
  final ItemModel? item;

  /// يفتح النافذة ويُعيد نتيجة الحفظ (`true` عند النجاح).
  static Future<bool?> show(
    BuildContext context, {
    required TransactionModel transaction,
    required int availableStock,
    ItemModel? item,
  }) {
    return showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext context) => EditTransactionDialog(
        transaction: transaction,
        availableStock: availableStock,
        item: item,
      ),
    );
  }

  @override
  State<EditTransactionDialog> createState() => _EditTransactionDialogState();
}

class _EditTransactionDialogState extends State<EditTransactionDialog> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  late final TextEditingController _quantityController;
  late final TextEditingController _orderController;
  late final TextEditingController _vehicleController;
  late final TextEditingController _notesController;

  int? _stakeholderId;
  bool _isSaving = false;
  String? _errorMessage;

  TransactionModel get _transaction => widget.transaction;

  /// هل السند يخصم من الرصيد (صرف/إتلاف/بدل تالف)؟
  bool get _isOutflow =>
      _transaction.transactionType == TransactionTypes.outbound ||
      _transaction.transactionType == TransactionTypes.damage ||
      _transaction.transactionType == TransactionTypes.marketReplacement;

  int get _oldQuantity => _transaction.quantity.abs();

  int get _bottlesPerCarton =>
      widget.item?.bottleCount ?? AppConstants.bottlesPerCarton;

  /// أقصى كمية مسموح بها: الرصيد الحالي مضافًا إليه الكمية القديمة (لأن
  /// التعديل يعيد الكمية القديمة إلى المخزن قبل خصم الجديدة).
  int get _editableAvailable => widget.availableStock + _oldQuantity;

  int get _newQuantity => int.tryParse(_quantityController.text.trim()) ?? 0;

  @override
  void initState() {
    super.initState();
    _quantityController = TextEditingController(text: '$_oldQuantity');
    _orderController = TextEditingController(
      text: _transaction.orderReference ?? '',
    );
    _vehicleController = TextEditingController(
      text: _transaction.vehicleNumber ?? '',
    );
    _notesController = TextEditingController(text: _transaction.notes ?? '');
    _quantityController.addListener(_onChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        context.read<StakeholderProvider>().loadStakeholders(showLoader: false);
      }
    });
  }

  @override
  void dispose() {
    _quantityController
      ..removeListener(_onChanged)
      ..dispose();
    _orderController.dispose();
    _vehicleController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  void _onChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  StakeholderType get _stakeholderType =>
      _transaction.transactionType == TransactionTypes.inbound
      ? StakeholderType.driver
      : StakeholderType.distributor;

  List<StakeholderModel> _stakeholders(StakeholderProvider provider) =>
      _stakeholderType == StakeholderType.driver
      ? provider.drivers
      : provider.distributors;

  StakeholderModel? _selected(List<StakeholderModel> list) {
    for (final StakeholderModel stakeholder in list) {
      if (stakeholder.id == _stakeholderId) {
        return stakeholder;
      }
    }
    return null;
  }

  Future<void> _addStakeholder() async {
    final bool? added = await AddEditStakeholderDialog.show(
      context,
      initialType: _stakeholderType,
    );
    if (!mounted || added != true) {
      return;
    }
    final StakeholderModel? created = context
        .read<StakeholderProvider>()
        .lastSavedStakeholder;
    if (created == null) {
      return;
    }
    setState(() {
      _stakeholderId = created.id;
      if ((created.vehicleNumber ?? '').trim().isNotEmpty) {
        _vehicleController.text = created.vehicleNumber!.trim();
      }
    });
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    final StakeholderModel? stakeholder = _selected(
      _stakeholders(context.read<StakeholderProvider>()),
    );
    final String? partyName = stakeholder?.name ?? _transaction.partyName;

    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });

    final TransactionProvider provider = context.read<TransactionProvider>();
    final TransactionModel? updated = await provider.updateTransactionDetails(
      transactionId: _transaction.id!,
      newQuantity: _newQuantity,
      partyName: partyName,
      orderReference: _orderController.text,
      vehicleNumber: _vehicleController.text,
      notes: _notesController.text,
    );

    if (!mounted) {
      return;
    }
    if (updated == null) {
      setState(() {
        _isSaving = false;
        _errorMessage = provider.errorMessage ?? 'تعذر حفظ التعديل.';
      });
      return;
    }
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final List<StakeholderModel> stakeholders = _stakeholders(
      context.watch<StakeholderProvider>(),
    );
    final StakeholderModel? selected = _selected(stakeholders);
    final int resultingBalance = _isOutflow
        ? _editableAvailable - _newQuantity
        : widget.availableStock - _oldQuantity + _newQuantity;
    final bool exceeds = _isOutflow && _newQuantity > _editableAvailable;
    final String partyHint = (_transaction.partyName ?? '').trim().isEmpty
        ? 'اختر الجهة'
        : _transaction.partyName!.trim();

    return AlertDialog(
      title: Row(
        children: <Widget>[
          const Icon(Icons.edit_rounded, size: 20, color: AppColors.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'تعديل بيانات السند ${_transaction.voucherNumber}',
              style: const TextStyle(fontSize: 14.5),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 420,
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.background,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppColors.divider),
                  ),
                  child: Text(
                    _isOutflow
                        ? 'المتاح للتعديل في هذا المخزن: '
                              '${AppFormatters.formatQuantityWithBottles(_editableAvailable, bottlesPerCarton: _bottlesPerCarton)}'
                        : 'رصيد المخزن الحالي: '
                              '${AppFormatters.formatQuantityWithBottles(widget.availableStock, bottlesPerCarton: _bottlesPerCarton)}',
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                TextFormField(
                  key: const Key('edit_transaction_quantity_field'),
                  controller: _quantityController,
                  keyboardType: TextInputType.number,
                  inputFormatters: <TextInputFormatter>[
                    FilteringTextInputFormatter.digitsOnly,
                  ],
                  textInputAction: TextInputAction.next,
                  decoration: InputDecoration(
                    labelText: 'الكمية بالكرتون',
                    suffixText: AppConstants.cartonUnit,
                    prefixIcon: const Icon(Icons.inventory_2_outlined),
                    errorMaxLines: 2,
                    fillColor: exceeds
                        ? AppColors.danger.withValues(alpha: 0.05)
                        : AppColors.surface,
                  ),
                  validator: (String? value) {
                    final int? quantity = int.tryParse((value ?? '').trim());
                    if (quantity == null || quantity <= 0) {
                      return 'أدخل كمية صحيحة أكبر من صفر';
                    }
                    if (_isOutflow && quantity > _editableAvailable) {
                      return 'الكمية تتجاوز المتاح للتعديل '
                          '($_editableAvailable كرتون)';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 6),
                Text(
                  _newQuantity > 0
                      ? 'ما يعادل ${AppFormatters.formatQuantityWithBottles(_newQuantity, bottlesPerCarton: _bottlesPerCarton)}'
                      : 'أدخل الكمية',
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  resultingBalance < 0
                      ? 'الرصيد بعد التعديل سالب (${AppFormatters.number(resultingBalance)} كرتون)'
                      : 'الرصيد بعد التعديل: '
                            '${AppFormatters.formatQuantityWithBottles(resultingBalance < 0 ? 0 : resultingBalance, bottlesPerCarton: _bottlesPerCarton)}',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: resultingBalance < 0
                        ? AppColors.danger
                        : AppColors.success,
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Expanded(
                      child: DropdownButtonFormField<StakeholderModel>(
                        key: const Key('edit_transaction_party_dropdown'),
                        value: selected,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'المندوب / الجهة',
                          prefixIcon: Icon(Icons.person_outline_rounded),
                        ),
                        hint: Text(
                          partyHint,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        items: stakeholders
                            .map(
                              (StakeholderModel stakeholder) =>
                                  DropdownMenuItem<StakeholderModel>(
                                    value: stakeholder,
                                    child: Text(
                                      stakeholder.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                            )
                            .toList(growable: false),
                        onChanged: (StakeholderModel? value) {
                          setState(() {
                            _stakeholderId = value?.id;
                            if (value?.vehicleNumber != null) {
                              _vehicleController.text = value!.vehicleNumber!
                                  .trim();
                            }
                          });
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton.filledTonal(
                      key: const Key('edit_transaction_add_stakeholder'),
                      tooltip: 'إضافة جهة جديدة',
                      onPressed: _isSaving ? null : _addStakeholder,
                      icon: const Icon(Icons.add_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                TextFormField(
                  key: const Key('edit_transaction_order_field'),
                  controller: _orderController,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(
                    labelText: 'رقم أمر الصرف / الإذن الإداري',
                    prefixIcon: Icon(Icons.receipt_long_outlined),
                  ),
                ),
                const SizedBox(height: 14),
                TextFormField(
                  key: const Key('edit_transaction_vehicle_field'),
                  controller: _vehicleController,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(
                    labelText: 'رقم اللوحة / السيارة',
                    prefixIcon: Icon(Icons.local_shipping_outlined),
                  ),
                ),
                const SizedBox(height: 14),
                TextFormField(
                  key: const Key('edit_transaction_notes_field'),
                  controller: _notesController,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'ملاحظات (اختياري)',
                    alignLabelWithHint: true,
                  ),
                ),
                if (_errorMessage != null) ...<Widget>[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppColors.danger.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: AppColors.danger.withValues(alpha: 0.3),
                      ),
                    ),
                    child: Text(
                      _errorMessage!,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: AppColors.danger,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
          key: const Key('edit_transaction_cancel_button'),
          onPressed: _isSaving ? null : () => Navigator.of(context).pop(false),
          child: const Text('إلغاء'),
        ),
        ElevatedButton.icon(
          key: const Key('edit_transaction_save_button'),
          onPressed: _isSaving ? null : _save,
          icon: _isSaving
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                  ),
                )
              : const Icon(Icons.save_rounded, size: 18),
          label: Text(_isSaving ? 'جارٍ الحفظ...' : 'حفظ التعديلات'),
        ),
      ],
    );
  }
}
