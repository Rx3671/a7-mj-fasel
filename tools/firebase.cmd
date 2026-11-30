@echo off
REM Firebase CLI launcher. Node is not on PATH on this machine, so full
REM executable paths are used here. ASCII only: cmd mis-parses UTF-8 comments.
REM
REM Usage:
REM   tools\firebase.cmd login
REM   tools\firebase.cmd deploy --only hosting:mj-a7-fasel
REM   tools\firebase.cmd deploy --only firestore:rules
set "NODE=C:\Users\mj\.dsh\dsh-runtimes\dsh-primary-runtime\dependencies\node\bin\node.exe"
set "FB=C:\Users\mj\AppData\Local\Temp\fbcli\node_modules\firebase-tools\lib\bin\firebase.js"

if not exist "%NODE%" goto nonode
if not exist "%FB%" goto nofb

"%NODE%" "%FB%" %*
exit /b %ERRORLEVEL%

:nonode
echo [x] Node not found at "%NODE%"
exit /b 1

:nofb
echo [x] firebase-tools not found at "%FB%"
echo     Reinstall it with:
echo     "%NODE%" "C:\Users\mj\.dsh\dsh-runtimes\dsh-primary-runtime\dependencies\pnpm\bin\pnpm.mjs" --dir "%TEMP%\fbcli" add firebase-tools
exit /b 1
