# 一个能把文件往外拖的小窗口，扮演资源管理器。
param([string]$List)
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type 'using System.Runtime.InteropServices; public static class D { [DllImport("user32.dll")] public static extern bool SetProcessDPIAware(); }'
[D]::SetProcessDPIAware() | Out-Null
$files = [string[]][IO.File]::ReadAllLines($List)
$f = New-Object Windows.Forms.Form
$f.FormBorderStyle = 'None'; $f.StartPosition = 'Manual'; $f.TopMost = $true; $f.BackColor = 'Gainsboro'
$f.Location = New-Object Drawing.Point 50, 200; $f.Size = New-Object Drawing.Size 200, 200
$f.Add_Shown({ [IO.File]::WriteAllText("$List.ready", '') })
$f.Add_MouseDown({
    $data = New-Object Windows.Forms.DataObject; $data.SetData([Windows.Forms.DataFormats]::FileDrop, $files)
    $f.DoDragDrop($data, [Windows.Forms.DragDropEffects]'Copy, Move, Link') | Out-Null
    $f.Close()
})
$t = New-Object Windows.Forms.Timer; $t.Interval = 60000; $t.Add_Tick({ $f.Close() }); $t.Start()
[Windows.Forms.Application]::Run($f)
