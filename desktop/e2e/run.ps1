# 在真的 Windows 桌面上，用真实的鼠标和键盘操作 QENC.exe，再逐个核对结果。
# 用法：powershell -File desktop\e2e\run.ps1 -Exe QENC.exe -OldCli qenc-decrypt-cli.exe -Compat <旧版做的密文> -Out <截图文件夹>
param([string]$Exe, [string]$OldCli, [string]$Compat, [string]$Out)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing, UIAutomationClient, UIAutomationTypes
Add-Type @'
using System; using System.Runtime.InteropServices;
public static class W {
  [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern void mouse_event(uint f, int x, int y, uint d, UIntPtr e);
  [DllImport("user32.dll")] public static extern void keybd_event(byte k, byte s, uint f, UIntPtr e);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out R r);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern IntPtr WindowFromPoint(P p);
  public struct P { public int X, Y; }
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr a, int x, int y, int w, int hh, uint f);
  public struct R { public int L, T, Right, B; }
  delegate bool Each(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] static extern bool EnumWindows(Each f, IntPtr l);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint p);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
  // 程序会顺带开几个看不见的小辅助窗口，要找的是最大的那个。
  public static IntPtr Biggest(int pid) {
    IntPtr best = IntPtr.Zero; int area = 10000;
    EnumWindows((h, l) => { uint p; GetWindowThreadProcessId(h, out p); R r;
      if (p == pid && IsWindowVisible(h) && GetWindowRect(h, out r)) { int a = (r.Right - r.L) * (r.B - r.T); if (a > area) { area = a; best = h; } }
      return true; }, IntPtr.Zero);
    return best;
  }
}
'@
[W]::SetProcessDPIAware() | Out-Null
New-Item -ItemType Directory -Force $Out | Out-Null
$Out = (Resolve-Path $Out).Path; $Compat = (Resolve-Path $Compat).Path; $OldCli = (Resolve-Path $OldCli).Path
$root = Join-Path $env:RUNNER_TEMP ("qenc-e2e-" + [guid]::NewGuid().ToString('N').Substring(0, 6))
$app = Join-Path $root '工具 QENC'; $src = Join-Path $root '我的资料'
New-Item -ItemType Directory -Force $app, $src | Out-Null
Copy-Item $Exe (Join-Path $app 'QENC.exe')
$env:QENC_CONFIG_DIR = Join-Path $root 'config'
$script:n = 0
$script:proc = $null

function Pass($t) { Write-Host "通过  $t" }
function Check($ok, $t) { if ($ok) { Pass $t } else { Shot '出错'; throw "没通过：$t" } }
function Hash($p) { (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash }
function Wait-For([scriptblock]$cond, [string]$what, [int]$sec = 25) {
  $end = (Get-Date).AddSeconds($sec)
  while ((Get-Date) -lt $end) { if (& $cond) { Start-Sleep -Milliseconds 500; Pass $what; return }; Start-Sleep -Milliseconds 150 }
  Shot '出错'; Get-ChildItem -Recurse $root | ForEach-Object { Write-Host $_.FullName $_.Length }
  throw "等不到：$what"
}
# 读屏软件能看到的内容：窗口里每一行字、每个按钮和它们的位置。
function Screen-Items {
  $r = Rect; $s = Scale
  $root = [Windows.Automation.AutomationElement]::FromHandle($script:h)
  foreach ($e in $root.FindAll('Descendants', [Windows.Automation.Condition]::TrueCondition)) {
    $c = $e.Current; if (-not $c.Name) { continue }; $b = $c.BoundingRectangle
    [pscustomobject]@{ Kind = $c.ControlType.ProgrammaticName -replace 'ControlType.', ''; Name = $c.Name
      X = [Math]::Round(($b.X - $r.L) / $s); Y = [Math]::Round(($b.Y - $r.T) / $s); W = [Math]::Round($b.Width / $s); H = [Math]::Round($b.Height / $s) }
  }
}
function Show-Screen($name) {
  Write-Host "画面  $name"
  try { foreach ($i in Screen-Items) {
    $out = if ($i.X -lt 0 -or $i.Y -lt 0 -or $i.X + $i.W -gt 460 -or $i.Y + $i.H -gt 348) { '  <- 超出窗口' } else { '' }
    Write-Host ("      {0,-9} {1,4},{2,-4} {3,3}x{4,-3} {5}{6}" -f $i.Kind, $i.X, $i.Y, $i.W, $i.H, $i.Name, $out) } } catch { Write-Host "      读不到：$_" }
}
function Rect { $r = New-Object W+R; [W]::GetWindowRect($script:h, [ref]$r) | Out-Null; $r }
function Scale { $r = Rect; ($r.Right - $r.L) / 460.0 }
function Shot($name) {
  $script:n++; $r = Rect; $m = 40
  Show-Screen $name
  $b = New-Object Drawing.Bitmap ($r.Right - $r.L + 2 * $m), ($r.B - $r.T + 2 * $m)
  $g = [Drawing.Graphics]::FromImage($b)
  $g.CopyFromScreen($r.L - $m, $r.T - $m, 0, 0, $b.Size)
  $b.Save((Join-Path $Out ('{0:00}-{1}.png' -f $script:n, $name)))
}
function Move-To($x, $y) { $r = Rect; $s = Scale; [W]::SetCursorPos([int]($r.L + $x * $s), [int]($r.T + $y * $s)) | Out-Null }
function Click($x, $y) {
  Move-To $x $y; Start-Sleep -Milliseconds 200
  $c = [Windows.Forms.Cursor]::Position; $q = New-Object W+P; $q.X = $c.X; $q.Y = $c.Y
  if ([W]::WindowFromPoint($q) -ne $script:h) { $r = Rect; Write-Host "鼠标下面不是 QENC：鼠标 $($c.X),$($c.Y) 窗口 $($r.L),$($r.T),$($r.Right),$($r.B) 前台 $([W]::GetForegroundWindow()) 本窗口 $($script:h)" }
  [W]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 80
  [W]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 400
}
function Key([byte[]]$keys) {
  foreach ($k in $keys) { [W]::keybd_event($k, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 40 }
  [array]::Reverse($keys)
  foreach ($k in $keys) { [W]::keybd_event($k, 0, 2, [UIntPtr]::Zero); Start-Sleep -Milliseconds 40 }
}
function Start-App([string[]]$files) {
  $a = @{ FilePath = (Join-Path $app 'QENC.exe'); PassThru = $true; WorkingDirectory = $root
          RedirectStandardError = (Join-Path $root 'stderr.txt') }
  if ($files) { $a.ArgumentList = ($files | ForEach-Object { '"' + $_ + '"' }) }
  $script:proc = Start-Process @a
  $end = (Get-Date).AddSeconds(40)
  do { Start-Sleep -Milliseconds 300; $script:h = [W]::Biggest($script:proc.Id) } while ($script:h -eq [IntPtr]::Zero -and -not $script:proc.HasExited -and (Get-Date) -lt $end)
  if ($script:proc.HasExited -or $script:h -eq [IntPtr]::Zero) { Get-Content (Join-Path $root 'stderr.txt'); throw 'QENC 没能打开窗口' }
  [W]::SetWindowPos($script:h, [IntPtr](-1), 420, 160, 0, 0, 1) | Out-Null
  [W]::SetForegroundWindow($script:h) | Out-Null
  Start-Sleep -Seconds 2
}
function Stop-App {
  Click 434 24
  if (-not $script:proc.WaitForExit(10000)) { $script:proc.Kill(); throw 'QENC 没有正常退出' }
}
# 另开一个小窗口当「资源管理器」，按住鼠标把文件真的拖过去。
function Drag([string[]]$files, [string]$shot) {
  $list = Join-Path $root 'drag.txt'; [IO.File]::WriteAllLines($list, $files)
  $p = Start-Process powershell -PassThru -WindowStyle Hidden -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSScriptRoot\drag-source.ps1`"", "`"$list`""
  $ready = "$list.ready"; $end = (Get-Date).AddSeconds(40)
  while (-not (Test-Path $ready)) { if ((Get-Date) -gt $end) { throw '拖放来源没启动' }; Start-Sleep -Milliseconds 100 }
  Remove-Item $ready; Start-Sleep -Milliseconds 600
  [W]::SetCursorPos(150, 300) | Out-Null; Start-Sleep -Milliseconds 200
  [W]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 300
  $r = Rect; $s = Scale; $tx = $r.L + 230 * $s; $ty = $r.T + 180 * $s
  for ($i = 1; $i -le 20; $i++) { [W]::SetCursorPos([int](150 + ($tx - 150) * $i / 20), [int](300 + ($ty - 300) * $i / 20)) | Out-Null; Start-Sleep -Milliseconds 30 }
  Start-Sleep -Milliseconds 700
  if ($shot) { Shot $shot }
  [W]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero)
  $p.WaitForExit(10000) | Out-Null
}

try {
  # 1. 第一次打开，生成密钥
  Start-App; Shot '第一次打开'
  $r0 = Rect; Move-To 160 24; [W]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 200
  foreach ($d in 10, 30, 60) { [W]::SetCursorPos([int]($r0.L + 160 + $d), [int]($r0.T + 24 + $d)) | Out-Null; Start-Sleep -Milliseconds 100 }
  [W]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 500; $r1 = Rect
  Write-Host "窗口从 $($r0.L),$($r0.T) 拖到 $($r1.L),$($r1.T)"
  Click 171 226
  Wait-For { (Get-ChildItem $app -Recurse -Filter *.qkey).Count -eq 3 -and (Get-ChildItem $app -Recurse -Filter public.qpub).Count -eq 1 } '点按钮生成一组密钥，放在程序旁边'
  Shot '生成密钥'
  $keys = Get-ChildItem $app -Recurse -Filter *.qkey
  Click 306 252; Shot '首页'

  # 2. 拖文件进来就加密，旧版命令行能解开
  $a = Join-Path $src '报告 2026.txt'; [IO.File]::WriteAllText($a, "你好`r`n" * 5000)
  Drag @($a) '拖着文件'
  $enc = Join-Path $app '报告 2026.txt.qage'
  Wait-For { Test-Path -LiteralPath $enc } '拖入文件后自动加密，成品在程序旁边'
  Shot '加密完成'
  $back = Join-Path $root 'old-cli.txt'
  & $OldCli --input $enc --key $keys[0].FullName --key $keys[2].FullName --output $back --json | Out-Host
  Check ((Hash $back) -eq (Hash $a)) '新版加密的文件，1.1.0 旧版能解开，内容一致'
  $acl = (Get-Acl -LiteralPath $enc)
  Check ($acl.AreAccessRulesProtected -and $acl.Access.Count -le 2) '成品仍只有本人和系统能读'

  # 3. 旧版的密文：缺私钥时提示，拖入私钥后自动接着解
  Drag @((Join-Path $Compat 'old-small.bin.qage')) $null
  Start-Sleep -Seconds 1; Shot '缺私钥'
  Drag @((Join-Path $Compat 'A.txt'), (Join-Path $Compat 'C.txt')) '拖着密钥'
  $dec = Join-Path $app 'old-small.bin'
  Wait-For { Test-Path -LiteralPath $dec } '补上两把私钥后自动接着解密'
  Check ((Hash $dec) -eq (Hash (Join-Path $Compat 'old-small.bin'))) '1.1.0 旧版加密的文件，新版能解开，内容一致'
  Shot '解密完成'

  # 4. 粘贴：带引号的路径文字、在资源管理器里复制的文件
  $b = Join-Path $src '贴 路径.bin'; $bytes = New-Object byte[] 3000001; (New-Object Random 7).NextBytes($bytes); [IO.File]::WriteAllBytes($b, $bytes)
  [Windows.Forms.Clipboard]::SetText('"' + $b + '"')
  [W]::SetForegroundWindow($script:h) | Out-Null; Key @(0x11, 0x56)
  Wait-For { Test-Path -LiteralPath (Join-Path $app '贴 路径.bin.qage') } 'Ctrl+V 粘贴「复制为路径」的文字'
  $c = Join-Path $src '复制的文件.dat'; [IO.File]::WriteAllBytes($c, $bytes)
  $files = New-Object Collections.Specialized.StringCollection; $files.Add($c) | Out-Null
  [Windows.Forms.Clipboard]::SetFileDropList($files)
  Key @(0x11, 0x56)
  Wait-For { Test-Path -LiteralPath (Join-Path $app '复制的文件.dat.qage') } 'Ctrl+V 粘贴直接复制的文件'
  [Windows.Forms.Clipboard]::SetText('这不是路径'); Key @(0x11, 0x56); Start-Sleep -Milliseconds 700; Shot '粘贴无效'

  # 5. 同名不覆盖
  $before = Hash $enc
  Drag @($a) $null
  Wait-For { Test-Path -LiteralPath (Join-Path $app '报告 2026 (2).txt.qage') } '同名时另起名字'
  Check ((Hash $enc) -eq $before) '原来的成品没有被动过'

  # 6. 整个文件夹
  $tree = Join-Path $root '相册'; New-Item -ItemType Directory -Force (Join-Path $tree '海边\第二天') | Out-Null
  [IO.File]::WriteAllText((Join-Path $tree '1.txt'), '1'); [IO.File]::WriteAllText((Join-Path $tree '海边\第二天\2.txt'), '2')
  Drag @($tree) $null; Start-Sleep -Milliseconds 800; Shot '文件夹确认'
  Click 171 220
  Wait-For { Test-Path -LiteralPath (Join-Path $app '相册\海边\第二天\2.txt.qage') } '文件夹按原来的层次加密'
  Shot '多个完成'

  # 7. 损坏的文件：不留半成品
  $bad = Join-Path $src '坏的.bin.qage'; $x = [IO.File]::ReadAllBytes((Join-Path $Compat 'old-small.bin.qage')); $x[$x.Length - 3] = $x[$x.Length - 3] -bxor 1; [IO.File]::WriteAllBytes($bad, $x)
  Drag @($bad) $null; Start-Sleep -Seconds 2; Shot '损坏的文件'
  Check (-not (Test-Path -LiteralPath (Join-Path $app '坏的.bin'))) '损坏的文件解不开，也不留半成品'

  # 8. 大文件，中途取消
  $big = Join-Path $src '大文件.bin'; & fsutil file createnew $big 6442450944 | Out-Null
  Drag @($big) $null; Start-Sleep -Milliseconds 1500; Shot '正在加密'
  Key @(0x1B); Start-Sleep -Seconds 3; Shot '取消'
  Check (-not (Get-ChildItem $app -Force | Where-Object { $_.Name -like '.qenc-tmp-*' -or $_.Name -like '大文件*' })) '中途取消，临时文件清理干净'
  Remove-Item -LiteralPath $big

  # 9. 密钥页和设置页，改成存到源文件旁边
  Click 332 24; Shot '密钥页'; Key @(0x1B)
  Click 366 24; Shot '设置页'
  Click 306 76; Start-Sleep -Milliseconds 400; Shot '设置页-源文件旁边'; Key @(0x1B)
  $d = Join-Path $src '旁边.txt'; [IO.File]::WriteAllText($d, 'x')
  Drag @($d) $null
  Wait-For { Test-Path -LiteralPath "$d.qage" } '成品改存到源文件旁边'
  $script:proc.Refresh(); Write-Host ('内存 {0:N0} MB' -f ($script:proc.WorkingSet64 / 1MB))
  Stop-App; Pass '正常退出'

  # 10. 重新打开：记得密钥；把文件拖到程序图标上（启动参数）也能用
  Start-App @("$d.qage"); Start-Sleep -Seconds 1; Shot '用参数打开'
  Check (Test-Path -LiteralPath (Join-Path $src '旁边 (2).txt')) '重新打开后还记得密钥，直接解密'
  Stop-App
  $conf = Get-Content -Raw -Encoding UTF8 (Join-Path $env:QENC_CONFIG_DIR 'settings.json')
  Check ($conf -notmatch 'AGE-SECRET') '设置里没有私钥内容'
  Write-Host '全部通过'
} finally {
  if ($script:proc -and -not $script:proc.HasExited) { $script:proc.Kill() }
}
