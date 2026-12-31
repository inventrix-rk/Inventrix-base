import 'package:drift/drift.dart';
import 'package:inventrix/core/errors/domain_exception.dart';
import 'package:inventrix/core/utils/write_statement.dart';

/// Thrown when a business change is attempted without a valid licence.
final class LicenseRestrictedException extends DomainException {
  /// Creates the exception.
  const LicenseRestrictedException()
    : super(
        'Your licence does not allow changes. Your data is safe; you can '
        'still view, export and back it up. Open More > Licence.',
      );
}

/// Enforces the licence below every repository and service: all business
/// writes pass through here, whichever screen started them.
///
/// Nothing is blocked until [arm] is called, so migrations and start-up
/// seeding always run.
final class LicenseWriteGuard extends QueryInterceptor {
  /// Creates a guard asking [canWrite] before every business change.
  LicenseWriteGuard(this.canWrite);

  /// Whether the licence currently allows changes.
  final bool Function() canWrite;

  bool _armed = false;

  /// Starts enforcing.
  void arm() => _armed = true;

  void _check(String sql) {
    if (_armed && changesBusinessData(sql) && !canWrite()) {
      throw const LicenseRestrictedException();
    }
  }

  @override
  Future<void> runBatched(
    QueryExecutor executor,
    BatchedStatements statements,
  ) {
    statements.statements.forEach(_check);
    return super.runBatched(executor, statements);
  }

  @override
  Future<void> runCustom(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    _check(statement);
    return super.runCustom(executor, statement, args);
  }

  @override
  Future<int> runInsert(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    _check(statement);
    return super.runInsert(executor, statement, args);
  }

  @override
  Future<int> runUpdate(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    _check(statement);
    return super.runUpdate(executor, statement, args);
  }

  @override
  Future<int> runDelete(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    _check(statement);
    return super.runDelete(executor, statement, args);
  }

  // Drift runs `INSERT ... RETURNING` and `UPDATE ... RETURNING` as selects.
  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    _check(statement);
    return super.runSelect(executor, statement, args);
  }
}
