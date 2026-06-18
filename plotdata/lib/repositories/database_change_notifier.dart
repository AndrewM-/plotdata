import 'dart:async';

class DatabaseChangeNotifier {
  DatabaseChangeNotifier._();
  static final DatabaseChangeNotifier instance = DatabaseChangeNotifier._();

  final StreamController<void> _controller = StreamController<void>.broadcast();

  Stream<void> get changes => _controller.stream;

  void notify() {
    if (!_controller.isClosed) {
      _controller.add(null);
    }
  }
}
