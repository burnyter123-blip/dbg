abstract class Problem implements Exception {
  const Problem(this.message);

  final String message;

  @override
  String toString() => message;
}
