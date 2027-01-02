# Delete all data

More > Settings > Data > **Delete all data**. The user types `DELETE`; "Back up
first" opens the backup screen instead. The app then closes the database,
deletes, and starts again at the introduction, followed by the choice between
setting up a company and restoring a backup.

**Deleted:** the database and its upgrade/restore copies, pictures, logo and
receipts, auditor exports, the backup copies kept inside the app, and pending
reminders.

**Kept:** the licence, the device identity, the database encryption key, and
backups saved or shared outside the app.

Only files with names the app generates are removed, and folders only when
empty, because on Windows the data folder is the user's *Documents* folder.

A marker file is written first, so a deletion cut off by a crash is finished
at the next start, before the database is opened.

Check on a real phone and PC: delete, set up again, then delete and restore
from a backup that was saved outside the app.
