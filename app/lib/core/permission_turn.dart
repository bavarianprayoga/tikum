/// Android shows one runtime permission dialog at a time. A request made
/// while another dialog is open gets an empty answer: geolocator then never
/// completes, and firebase_messaging reads it as denied. Every permission
/// request (notifications in push.dart, location in location.dart) goes
/// through here, so each one starts after the previous one is answered.
Future<T> inPermissionTurn<T>(Future<T> Function() request) {
  final turn = _lastTurn.then((_) => request());
  _lastTurn = turn.then<void>((_) {}, onError: (Object _) {});
  return turn;
}

Future<void> _lastTurn = Future<void>.value();
