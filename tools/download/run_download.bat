@echo off
REM ===========================================================================
REM  VI-FLO - run the weekly job now, on this machine
REM
REM  Double-click this to run the weekly job here: pull the metadata and the
REM  data, fetch whatever ZentraCloud has that you do not, bring Product 2 up
REM  to date, publish it, and send the weekly email.
REM
REM  The same job GitHub Actions runs every Monday - for when GitHub's run
REM  cannot, or you want it now. It waits rather than run alongside a run
REM  going on GitHub. Safe to run whenever: it only fetches what is missing,
REM  and git keeps whatever another machine changed meanwhile.
REM ===========================================================================

setlocal

echo.
echo  ==========================================
echo    VI-FLO - run the weekly job now
echo  ==========================================
echo.
echo  This will:
echo    1. Update the engine from GitHub
echo    2. Pull the metadata and the data
echo    3. Fetch new readings from ZentraCloud
echo    4. Rebuild and publish Product 2
echo    5. Send it all, and the weekly email
echo.
echo  It runs the newest release, and stops if the job is
echo  already running on GitHub Actions.
echo.

set /p CONFIRM="  Continue? (Y/N): "
if /i not "%CONFIRM%"=="Y" (
  echo.
  echo  Cancelled - nothing was changed.
  echo.
  pause
  exit /b 0
)

REM --- Find Rscript -----------------------------------------------------------
REM  On PATH is the normal case. The fallbacks cover a default install where
REM  the installer did not add it.
set RSCRIPT=

where Rscript.exe >nul 2>&1
if %ERRORLEVEL%==0 set RSCRIPT=Rscript.exe

if "%RSCRIPT%"=="" (
  for /f "delims=" %%i in ('dir /b /o-n "C:\Program Files\R\R-*" 2^>nul') do (
    if exist "C:\Program Files\R\%%i\bin\Rscript.exe" (
      set "RSCRIPT=C:\Program Files\R\%%i\bin\Rscript.exe"
      goto :found
    )
  )
)
:found

if "%RSCRIPT%"=="" (
  echo.
  echo  X Rscript.exe could not be found.
  echo    Add R to your PATH, or edit this file to point at it directly.
  echo.
  pause
  exit /b 1
)

if "%VI_FLO_ENGINE_ROOT%"=="" (
  echo.
  echo  X VI_FLO_ENGINE_ROOT is not set.
  echo    Run setup_win.exe in the engine repo, then try again.
  echo.
  pause
  exit /b 1
)

set JOB_SCRIPT=%VI_FLO_ENGINE_ROOT%\code\jobs\download_job.R

if not exist "%JOB_SCRIPT%" (
  echo.
  echo  X The job script is missing:
  echo    %JOB_SCRIPT%
  echo    Pull the latest engine repo, then try again.
  echo.
  pause
  exit /b 1
)

REM --- Update the engine before R reads anything -------------------------------
REM  Same reason as the scheduled wrapper: R loads the job script at startup,
REM  so a pull from inside it only takes effect next time. Out here it applies
REM  to this run.
where git >nul 2>&1
if %ERRORLEVEL%==0 (
  pushd "%VI_FLO_ENGINE_ROOT%"
  REM  A label inside a parenthesised block is a trap: goto exits the whole
  REM  block, including the enclosing if, and execution lands in the else
  REM  branch - which is why this once reported "git is not on PATH"
  REM  immediately after successfully running git status. A flag variable
  REM  stays inside the block.
  set ENGINE_DIRTY=
  for /f "delims=" %%s in ('git status --porcelain 2^>nul') do set ENGINE_DIRTY=1

  if defined ENGINE_DIRTY (
    echo  ! uncommitted changes in the engine - not updating
  ) else (
    echo  Engine - pulling the latest code
    git pull --ff-only
    if errorlevel 1 echo  ! git pull failed - running with the code as it stands
  )
  popd
) else (
  echo  ! git is not on PATH - the engine was not updated
)

echo.
"%RSCRIPT%" "%JOB_SCRIPT%"
set JOB_STATUS=%ERRORLEVEL%

echo.
if %JOB_STATUS%==0 (
  echo  Finished.
) else (
  echo  Finished WITH PROBLEMS - read the messages above.
)
echo.
pause
exit /b %JOB_STATUS%
