@echo off
cd /d "%~dp0"
echo Building Flutter Web...
flutter build web --no-tree-shake-icons
if errorlevel 1 (
  echo.
  echo The Flutter Web build could not start. Check Flutter installation.
  pause
  exit /b 1
)
echo Starting the local Flask API at http://localhost:5000
python app.py
if errorlevel 1 (
  echo.
  echo The API could not start. Check Python and install requirements.txt.
  pause
)
