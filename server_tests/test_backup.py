from contextlib import closing
import sqlite3
import tempfile
import unittest
import zipfile
from pathlib import Path

from backup_attendance import create_backup


class AttendanceBackupTest(unittest.TestCase):
    def test_backup_contains_consistent_database_and_photo_files(self):
        with tempfile.TemporaryDirectory() as temporary_directory:
            root = Path(temporary_directory)
            database_path = root / "data" / "attendance.db"
            database_path.parent.mkdir()
            photos = root / "data" / "attendance_photos"
            photos.mkdir()
            (photos / "check-in.png").write_bytes(b"photo bytes")
            with closing(sqlite3.connect(database_path)) as connection:
                with connection:
                    connection.execute("CREATE TABLE sample (value TEXT)")
                    connection.execute("INSERT INTO sample VALUES ('saved')")

            backup = create_backup(
                database_path,
                photos,
                root / "backups",
            )

            with zipfile.ZipFile(backup) as archive:
                self.assertEqual(
                    set(archive.namelist()),
                    {"attendance.db", "photos/check-in.png"},
                )
                database_copy = root / "restored.db"
                database_copy.write_bytes(archive.read("attendance.db"))
                photo_bytes = archive.read("photos/check-in.png")
                with closing(sqlite3.connect(database_copy)) as connection:
                    value = connection.execute(
                        "SELECT value FROM sample"
                    ).fetchone()[0]
            self.assertEqual(value, "saved")
            self.assertEqual(photo_bytes, b"photo bytes")


if __name__ == "__main__":
    unittest.main()
