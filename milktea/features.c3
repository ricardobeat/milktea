module milktea;

<* Leave the remote control layer out (see control.c3 and control_off.c3). *>
$featdef NO_CONTROL;
<* Build for the browser: no tty (see tty.c3). *>
$featdef MILKTEA_WEB;
<* The JavaScript engine build on the web (see milktea-web/javascript.c3). *>
$featdef MILKTEA_JS;
