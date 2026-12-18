@echo off
:: Run once as Administrator. Lets your phone reach Beacon IV on this PC.
netsh advfirewall firewall delete rule name="Beacon IV Host" >nul 2>&1
netsh advfirewall firewall add rule name="Beacon IV Host" dir=in action=allow protocol=TCP localport=8765 profile=private,public
echo.
echo Done. Beacon IV can now be reached from your phone on port 8765.
pause
