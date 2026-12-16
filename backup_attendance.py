import os
import sqlite3
import zipfile
from contextlib import closing
from datetime import datetime, timezone
from pathlib import Path


def create_backup(
    database_path: Path,
    photo_directory: Path,
    backup_directory: Path,
) -> Path:
    if not database_path.is_file():
        raise FileNotFoundError(f"Database tidak ditemukan: {database_path}")

    backup_directory.mkdir(parents=True, exist_ok=True)
    timestamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%S%fZ")
    archive_path = backup_directory / f"attendance-{timestamp}.zip"
    snapshot_path = backup_directory / f".attendance-{timestamp}.db"
    temporary_archive = backup_directory / f".attendance-{timestamp}.zip.tmp"

    try:
        with closing(sqlite3.connect(database_path)) as source:
            with closing(sqlite3.connect(snapshot_path)) as snapshot:
                source.backup(snapshot)
                snapshot.commit()

        with zipfile.ZipFile(
            temporary_archive,
            mode="w",
            compression=zipfile.ZIP_DEFLATED,
        ) as archive:
            archive.write(snapshot_path, "attendance.db")
            if photo_directory.is_dir():
                for photo_path in photo_directory.rglob("*"):
                    if photo_path.is_file():
                        archive.write(
                            photo_path,
                            Path("photos") / photo_path.relative_to(photo_directory),
                        )

        os.replace(temporary_archive, archive_path)
        return archive_path
    finally:
        snapshot_path.unlink(missing_ok=True)
        temporary_archive.unlink(missing_ok=True)


def main() -> None:
    default_database = Path(__file__).resolve().parent / "data" / "attendance.db"
    database_path = Path(os.getenv("DATABASE_PATH", default_database))
    photo_directory = Path(
        os.getenv(
            "PHOTO_STORAGE_DIR",
            database_path.parent / "attendance_photos",
        )
    )
    backup_directory = Path(
        os.getenv("BACKUP_DIR", database_path.parent / "backups")
    )
    backup_path = create_backup(
        database_path,
        photo_directory,
        backup_directory,
    )
    print(f"Backup berhasil dibuat: {backup_path}")


if __name__ == "__main__":
    main()
