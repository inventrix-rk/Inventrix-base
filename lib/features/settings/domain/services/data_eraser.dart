/// Removes all business data from this device and starts the app afresh.
///
/// The licence, the device identity and the database key stay, and so do
/// backups the user saved or shared outside the app.
abstract interface class DataEraser {
  /// Deletes everything. The app is stopped and started again, so nothing of
  /// the calling screen survives this call. A failure is reported by the app
  /// after it restarts.
  Future<void> deleteAllData();
}
