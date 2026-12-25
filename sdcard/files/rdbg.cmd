@echo off
set agent=%~dp0rdbg-%PROCESSOR_ARCHITECTURE%.exe
if exist "%agent%" (
    start "" "%agent%" %*
) else (
    echo There is no agent for this kind of PC ^(%PROCESSOR_ARCHITECTURE%^).
    pause
)
