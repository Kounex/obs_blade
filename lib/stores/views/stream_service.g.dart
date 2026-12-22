// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'stream_service.dart';

// **************************************************************************
// StoreGenerator
// **************************************************************************

// ignore_for_file: non_constant_identifier_names, unnecessary_brace_in_string_interps, unnecessary_lambdas, prefer_expression_function_bodies, lines_longer_than_80_chars, avoid_as, avoid_annotating_with_dynamic, no_leading_underscores_for_local_identifiers

mixin _$StreamServiceStore on _StreamServiceStore, Store {
  late final _$serviceAtom = Atom(
    name: '_StreamServiceStore.service',
    context: context,
  );

  @override
  ObsStreamService? get service {
    _$serviceAtom.reportRead();
    return super.service;
  }

  @override
  set service(ObsStreamService? value) {
    _$serviceAtom.reportWrite(value, super.service, () {
      super.service = value;
    });
  }

  late final _$loadingAtom = Atom(
    name: '_StreamServiceStore.loading',
    context: context,
  );

  @override
  bool get loading {
    _$loadingAtom.reportRead();
    return super.loading;
  }

  @override
  set loading(bool value) {
    _$loadingAtom.reportWrite(value, super.loading, () {
      super.loading = value;
    });
  }

  late final _$loadAsyncAction = AsyncAction(
    '_StreamServiceStore.load',
    context: context,
  );

  @override
  Future<void> load({bool fresh = false}) {
    return _$loadAsyncAction.run(() => super.load(fresh: fresh));
  }

  late final _$refreshAsyncAction = AsyncAction(
    '_StreamServiceStore.refresh',
    context: context,
  );

  @override
  Future<void> refresh() {
    return _$refreshAsyncAction.run(() => super.refresh());
  }

  late final _$updateAsyncAction = AsyncAction(
    '_StreamServiceStore.update',
    context: context,
  );

  @override
  Future<StreamServiceUpdateResult> update({
    required ObsStreamService seen,
    required ObsStreamDestination destination,
    String key = '',
    String server = '',
  }) {
    return _$updateAsyncAction.run(
      () => super.update(
        seen: seen,
        destination: destination,
        key: key,
        server: server,
      ),
    );
  }

  late final _$_StreamServiceStoreActionController = ActionController(
    name: '_StreamServiceStore',
    context: context,
  );

  @override
  void _apply(ObsStreamService service) {
    final _$actionInfo = _$_StreamServiceStoreActionController.startAction(
      name: '_StreamServiceStore._apply',
    );
    try {
      return super._apply(service);
    } finally {
      _$_StreamServiceStoreActionController.endAction(_$actionInfo);
    }
  }

  @override
  String toString() {
    return '''
service: ${service},
loading: ${loading}
    ''';
  }
}
