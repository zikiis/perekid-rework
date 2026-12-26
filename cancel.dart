import 'dart:async';

class TransferError implements Exception {
  TransferError(this.message);
  final String message;
  @override
  String toString() => message;
}

class ConnectException implements Exception {
  ConnectException(this.message);
  final String message;
  @override
  String toString() => message;
}

class CancelToken {
  bool _cancelled = false;
  final List<void Function()> _callbacks = [];

  bool get isCancelled => _cancelled;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    for (final callback in List.of(_callbacks)) {
      callback();
    }
    _callbacks.clear();
  }

  /// Возвращает функцию отписки.
  void Function() onCancel(void Function() callback) {
    if (_cancelled) {
      callback();
      return () {};
    }
    _callbacks.add(callback);
    return () => _callbacks.remove(callback);
  }
}

/// Поток, который обрывается ошибкой при отмене и сохраняет паузы (backpressure).
Stream<List<int>> guardStream(Stream<List<int>> source, CancelToken token) {
  late final StreamController<List<int>> controller;
  StreamSubscription<List<int>>? subscription;
  void Function()? unregister;

  void abort(Object error) {
    subscription?.cancel();
    unregister?.call();
    if (!controller.isClosed) {
      controller.addError(error);
      controller.close();
    }
  }

  controller = StreamController<List<int>>(
    onListen: () {
      if (token.isCancelled) {
        abort(TransferError('Передача остановлена'));
        return;
      }
      subscription = source.listen(
        controller.add,
        onError: (Object error, StackTrace stack) => abort(error),
        onDone: () {
          unregister?.call();
          controller.close();
        },
      );
      unregister = token
          .onCancel(() => abort(TransferError('Передача остановлена')));
    },
    onPause: () => subscription?.pause(),
    onResume: () => subscription?.resume(),
    onCancel: () {
      unregister?.call();
      return subscription?.cancel();
    },
  );
  return controller.stream;
}
