#!/bin/bash
export DISPLAY=:0
echo 'running at ' `date` >> restart.out
pkill -f 'chromium' >>restart.out  2>&1
echo 'killall at ' `date` >> restart.out
/usr/bin/chromium-browser --kiosk --enable-features=OverlayScrollbar --check-for-update-interval=1 --simulate-critical-update --incognito -app https://live4.brownrice.com/embed/schoolhouse1  >>restart.out  2>&1 
echo 'ran at ' `date` >> restart.out
