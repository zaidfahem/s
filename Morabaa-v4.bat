@echo off
setlocal
set "MORABAA_FILE=%~f0"
powershell.exe -NoProfile -STA -Command "$s=[IO.File]::ReadAllText($env:MORABAA_FILE); & ([scriptblock]::Create($s.Substring($s.IndexOf('#MORABAA'+'-START'))))"
if errorlevel 1 pause
exit /b
#MORABAA-START
& {
$source = @'
$ErrorActionPreference='Stop'
$previousDpi=[IntPtr]::Zero
try{
 if(!('MorabaaDisplayV4' -as [type])){
  Add-Type -TypeDefinition 'using System;
using System.Runtime.InteropServices;
public static class MorabaaDisplayV4 {
 [DllImport("user32.dll")] public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr mode);
 [DllImport("user32.dll")] public static extern uint GetDpiForWindow(IntPtr window);
}'
 }
 $previousDpi=[MorabaaDisplayV4]::SetThreadDpiAwarenessContext([IntPtr](-4))
 if($previousDpi -eq [IntPtr]::Zero){$previousDpi=[MorabaaDisplayV4]::SetThreadDpiAwarenessContext([IntPtr](-2))}
}catch{}
try{
Add-Type -AssemblyName System.Windows.Forms,System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()
$script:busy=$false
function Note($s){
 $log.AppendText("$s"+[Environment]::NewLine)
 $log.Refresh()
 [Windows.Forms.Application]::DoEvents()
}
function Alert($s){[void][Windows.Forms.MessageBox]::Show($form,[string]$s,'Morabaa')}
function AddPath($name,$path,$origin){
 foreach($row in $list.Rows){if($row.Tag.Path -eq $path -and $row.Tag.Service -eq $name){return}}
 $idx=$list.Rows.Add()
 $row=$list.Rows[$idx]
 $row.Tag=[pscustomobject]@{Service=$name;Path=$path;Origin=$origin}
 $row.Cells[0].Value=($origin -eq 'SQL')
 $row.Cells[1].Value=[IO.Path]::GetFileName($path)
 $row.Cells[2].Value=$name
 $row.Cells[3].Value=$origin
 $row.Cells[4].Value=$path
 foreach($cell in $row.Cells){$cell.ToolTipText=$path}
 if($origin -ne 'SQL'){$row.Cells[3].Style.ForeColor=Color '#FFD28A'}
}
function SqlFiles($name){
 $server='.'
 if($name -ne 'MSSQLSERVER'){$server+='\' + $name.Substring(6)}
 $cn=New-Object System.Data.SqlClient.SqlConnection
 try {
  $cn.ConnectionString="Data Source=$server;Integrated Security=SSPI;Initial Catalog=master;Connect Timeout=4;Pooling=False;Application Name=Morabaa Rescue"
  $cn.Open()
  $q=$cn.CreateCommand()
  $q.CommandTimeout=8
  $q.CommandText="SELECT physical_name,type FROM sys.master_files WHERE database_id IN (SELECT database_id FROM sys.master_files WHERE database_id>4 AND (DB_NAME(database_id)=N'MorabaaDB' OR RIGHT(physical_name,14)=N'\MorabaaDB.mdf')) ORDER BY database_id,file_id"
  $r=$q.ExecuteReader()
  while($r.Read()){
   if([int]$r[1] -gt 1){throw 'Special storage detected - manual review required'}
   [string]$r[0]
  }
 }finally{$cn.Dispose()}
}
function Candidates($dirs){
 foreach($dir in $dirs){
  if(!$dir -or !(Test-Path -LiteralPath $dir -PathType Container)){continue}
  $todo=New-Object Collections.Stack
  $todo.Push($dir)
  while($todo.Count){
   $d=$todo.Pop()
   try{
    foreach($item in (Get-ChildItem -LiteralPath $d -Force -ErrorAction Stop)){
     if($item.Attributes -band [IO.FileAttributes]::ReparsePoint){continue}
     if($item.PSIsContainer){
      if($item.Name -notmatch '^(Morabaa_Rescue|Backup|Binn|Log|Install|TempDB)$'){$todo.Push($item.FullName)}
     }elseif($item.Name -match '^MorabaaDB(?:[_ -]?(?:data|log)?\d*)?\.(mdf|ndf|ldf)$'){$item.FullName}
    }
   }catch{Note "تعذرت قراءة $d - $_"}
  }
 }
}
function Roots($name){
 $key=Get-ItemProperty -LiteralPath ('HKLM:\SYSTEM\CurrentControlSet\Services\'+$name)
 if($key.ImagePath -match '(?i)^"?(.+?)\\Binn\\sqlservr.exe'){$matches[1]}
 $inst=$name -replace '^MSSQL\$',''
 foreach($base in 'HKLM:\SOFTWARE\Microsoft\Microsoft SQL Server','HKLM:\SOFTWARE\WOW6432Node\Microsoft\Microsoft SQL Server'){
  $map=Get-ItemProperty "$base\Instance Names\SQL" -ErrorAction SilentlyContinue
  if(!$map){continue}
  $id=$map.$inst
  if(!$id){continue}
  $p="$base\$id\MSSQLServer"
  $v=Get-ItemProperty $p -ErrorAction SilentlyContinue
  foreach($x in @($v.DefaultData,$v.DefaultLog)){if($x){$x}}
  $params=Get-ItemProperty "$p\Parameters" -ErrorAction SilentlyContinue
  foreach($a in $params.PSObject.Properties){if($a.Name -like 'SQLArg*' -and $a.Value -match '^-[dl](.+)$'){Split-Path $matches[1]}}
 }
}
function Scan {
 $list.Rows.Clear()
 $combo.Items.Clear()
 $log.Clear()
 $services=@(Get-Service -Name 'MSSQLSERVER','MSSQL$*' -ErrorAction SilentlyContinue)
 foreach($svc in $services){
  $n=$svc.Name
  [void]$combo.Items.Add($n)
  Note "$n  -  $($svc.Status)"
  $found=@()
  if($svc.Status -eq 'Running'){
   try{$found=@(SqlFiles $n)}catch{Note "$n  |  تعذّر الاتصال بالمحرك. راجع الملفات التي عُثر عليها بالاسم."}
  }
  if($found.Count){
   foreach($f in $found){AddPath $n $f 'SQL'}
  }else{
   try{
    $dirs=@(Roots $n | Sort-Object -Unique)
    foreach($f in (Candidates $dirs | Sort-Object -Unique)){AddPath $n $f 'بالاسم'}
   }catch{Note "$n - $_"}
  }
 }
 [void]$combo.Items.Add('OFFLINE')
 $combo.SelectedIndex=0
 $rootsPF=foreach($pf in @($env:ProgramFiles,[Environment]::GetEnvironmentVariable('ProgramFiles(x86)'),$env:ProgramW6432)){if($pf){"$pf\Microsoft SQL Server"}}
 foreach($f in (Candidates ($rootsPF | Sort-Object -Unique) | Sort-Object -Unique)){
  if(!($list.Rows | Where-Object {$_.Tag.Path -eq $f})){AddPath 'OFFLINE' $f 'غير مربوط'}
 }
 Note 'راجع الملفات المكتشفة بالاسم وحددها يدوياً. أضف أي ملفات أخرى تابعة للمربع فقط.'
 Note 'OFFLINE = ملفات غير مرتبطة بخدمة معروفة. اخترها فقط إذا تأكدت أن المحرك متوقف.'
 if(!$list.Rows.Count){Note 'لم يتم العثور على ملفات تلقائياً. استخدم زر إضافة ملفات.'}
}
function Destination([long]$size){
 foreach($letter in 'D','E'){
  try{
   $disk=New-Object IO.DriveInfo($letter)
   if(!$disk.IsReady -or $disk.DriveType -notin 'Fixed','Removable' -or $disk.AvailableFreeSpace -lt ($size+16MB)){continue}
   if($disk.DriveFormat -eq 'FAT32' -and $size -ge 4GB){continue}
   $target=Join-Path $disk.RootDirectory.FullName ('Morabaa_Rescue\'+(Get-Date -Format 'yyyyMMdd_HHmmss_fff')+'_'+[guid]::NewGuid().ToString('N').Substring(0,6))
   [void][IO.Directory]::CreateDirectory($target)
   [IO.File]::WriteAllText("$target\Report.txt","Morabaa Rescue  $(Get-Date)"+[Environment]::NewLine)
   return $target
  }catch{Note "$letter - $_"}
 }
 throw 'لا توجد مساحة أو صلاحية كتابة كافية على D أو E'
}
function State($name){(Get-Service -Name $name -ErrorAction Stop).Status.ToString()}
function WaitState($name,$status){
 $controller=Get-Service -Name $name
 $controller.WaitForStatus($status,[TimeSpan]::FromSeconds(120))
}
function StopOne($name){
 Note "Stopping  $name"
 Stop-Service -Name $name -ErrorAction Stop
 WaitState $name 'Stopped'
}
function RestoreOne($name){
 Note "Restarting  $name"
 if((State $name) -eq 'StopPending'){WaitState $name 'Stopped'}
 if((State $name) -eq 'Stopped'){Start-Service -Name $name -ErrorAction Stop}
 WaitState $name 'Running'
 Note "Running  $name"
}
function Transfer($files,$folder,$name){
 $handles=@()
 try{
  foreach($p in $files){$handles+=[IO.File]::Open($p,'Open','Read','Read')}
  for($i=0;$i -lt $files.Count;$i++){
   $src=$files[$i]
   $stream=$handles[$i]
   $leaf=[IO.Path]::GetFileName($src)
   $final=Join-Path $folder $leaf
   $out=$final+'.partial'
   Note "$name  $src"
   $dest=[IO.File]::Open($out,'CreateNew','Write','None')
   $sha=[Security.Cryptography.SHA256]::Create()
   try{
    $buf=New-Object byte[] (2MB)
    while(($count=$stream.Read($buf,0,$buf.Length)) -gt 0){
     $dest.Write($buf,0,$count)
     [void]$sha.TransformBlock($buf,0,$count,$buf,0)
     $bar.Value=[int](100*$stream.Position/$stream.Length)
     [Windows.Forms.Application]::DoEvents()
    }
    [void]$sha.TransformFinalBlock($buf,0,0)
    $hash=[BitConverter]::ToString($sha.Hash).Replace('-','')
    $dest.Flush($true)
   }finally{$dest.Dispose();$sha.Dispose()}
   if(!$stream.Length -or (Get-Item -LiteralPath $out).Length -ne $stream.Length){throw "Invalid size $src"}
   "$hash  $leaf  |  $name  |  $src" | Add-Content -LiteralPath "$folder\SHA256.txt" -Encoding UTF8
   [pscustomobject]@{File=$out;Final=$final;Hash=$hash}
  }
 }finally{foreach($h in $handles){$h.Dispose()}}
}
function Rescue($name,$files,$root){
 $folder=$root
 if($script:multi){$folder=Join-Path $root $name}
 [void][IO.Directory]::CreateDirectory($folder)
 $names=@{}
 foreach($path in $files){
  $leaf=[IO.Path]::GetFileName($path)
  if($names.ContainsKey($leaf) -or [IO.File]::Exists("$folder\$leaf") -or [IO.File]::Exists("$folder\$leaf.partial")){
   throw "اسم ملف مكرر داخل المحرك، لم يتم استبداله  $name  $leaf"
  }
  $names[$leaf]=$true
 }
 $restart=$false
 $agent=$null
 try{
  if($name -ne 'OFFLINE'){
   $stateNow=State $name
   if($stateNow -eq 'Running'){
    $deps=@((Get-Service -Name $name).DependentServices | Where-Object {$_.Status -ne 'Stopped'})
    $expected=if($name -eq 'MSSQLSERVER'){'SQLSERVERAGENT'}else{$name -replace '^MSSQL','SQLAgent'}
    if(@($deps | Where-Object {$_.Name -ne $expected -or $_.Status -ne 'Running'}).Count){throw 'Other dependent services active. Stop them manually first.'}
    if($deps.Count){$agent=$expected; StopOne $agent}
    $restart=$true
    StopOne $name
   }
   if((State $name) -ne 'Stopped'){throw 'Engine is not stopped'}
  }
  $results=@(Transfer $files $folder $name)
 }finally{
  $errorsList=@()
  foreach($s in @($(if($restart){$name}),$agent)){
   if($s){try{RestoreOne $s}catch{$errorsList+="RESTART FAILED $s - $_"}}
  }
  if($errorsList.Count){$script:critical=$true;throw ($errorsList -join ' / ')}
 }
 Note "SHA256  $name"
 foreach($r in $results){
  if((Get-FileHash -LiteralPath $r.File -Algorithm SHA256).Hash -ne $r.Hash){throw "Hash mismatch $($r.File)"}
 }
 foreach($r in $results){[IO.File]::Move($r.File,$r.Final)}
}
function RunCopy{
 [void]$list.EndEdit()
 $rows=@($list.Rows | Where-Object {$_.Cells[0].Value} | ForEach-Object {$_.Tag})
 if(!$rows.Count){throw 'حدد ملفات المربع أولاً'}
 $groups=@($rows | Group-Object Service)
 $total=0L
 $seen=@{}
 foreach($g in $groups){
  $paths=@($g.Group.Path)
  if(!($paths -match '\.mdf$') -or !($paths -match '\.ldf$')){throw "حدد MDF و LDF معاً لكل محرك  $($g.Name)"}
  foreach($row in $list.Rows){
   if($row.Tag.Service -eq $g.Name -and $row.Tag.Origin -eq 'SQL' -and !$row.Cells[0].Value){throw 'حدد كل الملفات التابعة للقاعدة التي اكتشفها SQL'}
  }
  foreach($p in $paths){
   if($seen.ContainsKey($p)){throw "ملف مكرر بين محركين $p"}
   $seen[$p]=$true
   if($p -notmatch '^[A-Za-z]:\\' -or $p -notmatch '\.(mdf|ldf|ndf)$'){throw "Unsupported file $p"}
   $total+=(Get-Item -LiteralPath $p -Force).Length
  }
 }
 $root=Destination $total
 $script:lastFolder=$root
 $openButton.Visible=$true
 $script:multi=($groups.Count -gt 1)
 Note $root
 $msg="سيتم إيقاف كل محرك محدد يعمل ثم إعادة تشغيله بعد النسخ. سيتوقف العمل بكل قواعده مؤقتاً. أغلق البرنامج عند جميع المستخدمين وتأكد من اختيار كل ملفات المربع فقط. لا تغلق النافذة أثناء النسخ."
 $msg+=[Environment]::NewLine+($groups.Name -join ', ')+[Environment]::NewLine+$root
 if([Windows.Forms.MessageBox]::Show($form,$msg,'Morabaa','YesNo','Warning','Button2') -ne 'Yes'){return}
 $script:critical=$false
 $ok=0
 foreach($g in $groups){
  try{
   Rescue $g.Name @($g.Group.Path) $root
   Note "VERIFIED  $($g.Name)"
   $ok++
  }catch{Note "FAILED  $($g.Name)  $_"}
  $log.Text | Set-Content -LiteralPath "$root\Report.txt" -Encoding UTF8
  if($script:critical){Alert 'تعذر إعادة تشغيل خدمة. راجع السجل وشغل الخدمة يدوياً فوراً';break}
 }
 Alert "عدد المجموعات التي تطابقت ملفاتها  $ok / $($groups.Count)  . راجع السجل. التطابق لا يضمن صلاحية استرجاع القاعدة."
}
function BusyRun($action){
 if($script:busy){return}
 $script:busy=$true
 try{
  foreach($c in @($scanButton,$copyButton,$addButton,$combo,$list)){$c.Enabled=$false}
  & $action
 }catch{Note "ERROR  $_";Alert $_.Exception.Message}
 finally{
  foreach($c in @($scanButton,$copyButton,$addButton,$combo,$list)){$c.Enabled=$true}
  $script:busy=$false
  UpdateCount
 }
}
function Color($hex){[Drawing.ColorTranslator]::FromHtml($hex)}
$form=New-Object Windows.Forms.Form
$form.Text='Morabaa Rescue  4.0   |   إنقاذ ملفات المربع'
$form.StartPosition='CenterScreen'
$form.AutoScaleMode='None'
$form.BackColor=Color '#101720'
$graphics=$form.CreateGraphics()
$scale=$graphics.DpiX/96.0
$graphics.Dispose()
try{
 $dpi=[MorabaaDisplayV4]::GetDpiForWindow($form.Handle)
 if($dpi -ge 96){$scale=$dpi/96.0}
}catch{}
$screen=[Windows.Forms.Screen]::FromControl($form).WorkingArea
function Px([double]$v){[int][Math]::Round($v*$scale)}
$form.Font=[Drawing.Font]::new('Segoe UI',(Px 16),[Drawing.FontStyle]::Regular,[Drawing.GraphicsUnit]::Pixel)
$form.ClientSize=[Drawing.Size]::new([Math]::Min((Px 1040),$screen.Width-36),[Math]::Min((Px 615),$screen.Height-66))
$form.MinimumSize=[Drawing.Size]::new([Math]::Min((Px 760),$screen.Width),[Math]::Min((Px 465),$screen.Height))
$tips=New-Object Windows.Forms.ToolTip
$tips.AutoPopDelay=18000
function Control($type,$caption,$help){
 $c=New-Object ("Windows.Forms."+$type)
 $c.Text=$caption
 $c.ForeColor=Color '#EDF4FF'
 $c.BackColor=Color '#1B2838'
 if($type -eq 'Button'){
  $c.FlatStyle='Flat'
  $c.FlatAppearance.BorderSize=0
  $c.BackColor=Color '#293D55'
  $c.Cursor='Hand'
 }
 if($type -eq 'Label'){$c.BackColor=$form.BackColor;$c.TextAlign='MiddleRight';$c.AutoEllipsis=$true}
 if($help){$tips.SetToolTip($c,$help)}
 $form.Controls.Add($c)
 return $c
}
$title=Control Label 'إنقاذ ملفات المربع' ''
$title.Font=[Drawing.Font]::new('Segoe UI',(Px 23),[Drawing.FontStyle]::Bold,[Drawing.GraphicsUnit]::Pixel)
$counter=Control Label '' ''
$counter.TextAlign='MiddleLeft'
$counter.ForeColor=Color '#64E2CB'
$scanButton=Control Button 'إعادة البحث' 'يعيد فحص المحركات والمجلدات ويلغي التحديد والإضافات اليدوية السابقة.'
$combo=Control ComboBox '' 'هذا الاختيار يخص إضافة الملفات يدوياً فقط. مربعات الجدول هي التي تحدد ما يُنسخ.'
$combo.DropDownStyle='DropDownList'
$combo.FlatStyle='Flat'
$combo.DrawMode='OwnerDrawFixed'
$combo.ItemHeight=Px 22
$combo.Add_DrawItem({
 $e=$_
 $brush=[Drawing.SolidBrush]::new($combo.BackColor)
 try{
  $e.Graphics.FillRectangle($brush,$e.Bounds)
  if($e.Index -ge 0){
   $txt=[string]$combo.Items[$e.Index]
   [Windows.Forms.TextRenderer]::DrawText($e.Graphics,$txt,$combo.Font,$e.Bounds,$combo.ForeColor, [Windows.Forms.TextFormatFlags]'Left,VerticalCenter,EndEllipsis,NoPrefix')
   $e.DrawFocusRectangle()
  }
 }finally{$brush.Dispose()}
})
$combo.DropDownWidth=Px 320
$manual=Control Label 'محرك الإضافة' ''
$addButton=Control Button 'إضافة ملفات' 'اختر ملفات المربع للمحرك المجاور ثم علّم الملفات المضافة في الجدول.'
$openButton=Control Button 'فتح مجلد النسخ' 'يفتح مجلد آخر عملية في هذه الجلسة.'
$copyButton=Control Button 'نسخ الملفات المحددة' 'يطلب التأكيد ثم يوقف المحرك العامل مؤقتاً، وينسخ الملفات ويعيد تشغيله ويتحقق من النسخة.'
$copyButton.BackColor=Color '#52DFBD'
$copyButton.ForeColor=Color '#052B29'
$copyButton.Font=[Drawing.Font]::new($form.Font,[Drawing.FontStyle]::Bold)
$hint=Control Label 'حدّد الملفات من خانة النسخ. اضغط على اسم الملف لعرض مساره أدناه.' ''
$hint.ForeColor=Color '#E9F2FF'
$destLabel=Control Label 'الحفظ التلقائي   ‎D  →  E‎' ''
$destLabel.ForeColor=Color '#BCD0E5'
$list=Control DataGridView '' ''
$list.BackgroundColor=Color '#162130'
$list.BorderStyle='None'
$list.GridColor=Color '#2B3C51'
$list.EnableHeadersVisualStyles=$false
$list.ColumnHeadersDefaultCellStyle.BackColor=Color '#293D55'
$list.ColumnHeadersDefaultCellStyle.ForeColor=Color '#D9E5F6'
$list.ColumnHeadersDefaultCellStyle.SelectionBackColor=Color '#293D55'
$list.ColumnHeadersDefaultCellStyle.Alignment='MiddleCenter'
$list.DefaultCellStyle.BackColor=Color '#1B2838'
$list.DefaultCellStyle.ForeColor=Color '#F1F6FF'
$list.DefaultCellStyle.SelectionBackColor=Color '#254863'
$list.DefaultCellStyle.SelectionForeColor=[Drawing.Color]::White
$list.AlternatingRowsDefaultCellStyle.BackColor=Color '#162130'
$list.RowHeadersVisible=$false
$list.AllowUserToAddRows=$false
$list.AllowUserToDeleteRows=$false
$list.AllowUserToResizeRows=$false
$list.SelectionMode='FullRowSelect'
$list.MultiSelect=$false
$list.RowTemplate.Height=Px 36
$list.ColumnHeadersHeight=Px 36
$list.EditMode='EditOnEnter'
$check=New-Object Windows.Forms.DataGridViewCheckBoxColumn
$check.HeaderText='نسخ'
$check.Width=Px 52
[void]$list.Columns.Add($check)
foreach($item in @(@('file','اسم الملف',175),@('engine','المحرك',215),@('source','طريقة العثور',109),@('path','المسار الكامل',165))){
 $index=$list.Columns.Add($item[0],$item[1])
 $column=$list.Columns[$index]
 $column.ReadOnly=$true
 $column.Width=Px $item[2]
 $column.SortMode='NotSortable'
}
$list.Columns[4].Visible=$false
foreach($i in 1,2,3){
 $list.Columns[$i].AutoSizeMode='Fill'
 $list.Columns[$i].FillWeight=@(0,36,39,25)[$i]
}
$list.ColumnHeadersDefaultCellStyle.Font=[Drawing.Font]::new($form.Font,[Drawing.FontStyle]::Bold)
$detail=Control TextBox '' 'المسار الكامل للملف. يمكنك تحديد النص ونسخه.'
$detail.Multiline=$true
$detail.ReadOnly=$true
$detail.WordWrap=$true
$detail.ScrollBars='Vertical'
$detail.BackColor=Color '#213750'
$detail.ForeColor=Color '#FFFFFF'
$detail.BorderStyle='None'
function ShowPath{
 if($list.CurrentRow -and $list.CurrentRow.Tag){$detail.Text=$list.CurrentRow.Tag.Path}else{$detail.Clear()}
}
$list.Add_CurrentCellChanged({ShowPath})
$list.Add_SelectionChanged({ShowPath})
$list.Columns[3].DefaultCellStyle.Alignment='MiddleCenter'
$bar=Control ProgressBar '' 'تقدم نسخ الملف الحالي'
$section=Control Label 'سجل العملية' ''
$section.ForeColor=Color '#90B3DA'
$log=Control TextBox '' ''
$log.Multiline=$true
$log.ReadOnly=$true
$log.BorderStyle='None'
$log.BackColor=Color '#162130'
$log.ForeColor=Color '#F2F6FF'
$log.ScrollBars='Vertical'
function UpdateCount{
 ShowPath
 $num=@($list.Rows | Where-Object {$_.Cells[0].Value}).Count
 $counter.Text="المحدد  $num  من  $($list.Rows.Count)"
 $openButton.Visible=[bool]$script:lastFolder
 $copyButton.Enabled=($num -gt 0 -and !$script:busy)
}
function Place($c,$x,$y,$w,$h){$c.SetBounds((Px $x),(Px $y),(Px $w),(Px $h))}
function Arrange{
 $w=$form.ClientSize.Width/$scale
 $h=$form.ClientSize.Height/$scale
 $lh=[Math]::Max(56,[Math]::Min(114,[Math]::Round($h*0.17)))
 $bottom=$h-54
 $logTop=$bottom-$lh-12
 $gridEnd=$logTop-34
 Place $title ($w-365) 6 350 35
 Place $counter 16 7 270 32
 Place $scanButton ($w-148) 48 132 35
 Place $manual 380 48 148 35
 Place $combo 155 53 224 30
 Place $addButton 16 48 128 35
 Place $hint 16 86 ($w-32) 29
 Place $list 16 119 ($w-32) ([Math]::Max(60,$gridEnd-177))
 Place $detail 16 ($gridEnd-52) ($w-32) 52
 Place $bar 16 ($gridEnd+13) ($w-160) 8
 Place $section ($w-135) ($gridEnd+2) 118 29
 Place $log 16 $logTop ($w-32) $lh
 Place $copyButton ($w-219) $bottom 203 40
 Place $destLabel 186 $bottom ($w-422) 40
 Place $openButton 16 $bottom 158 40
}
$form.Add_Resize({if(!$form.IsDisposed -and $form.WindowState -ne 'Minimized'){Arrange}})
$list.Add_CurrentCellDirtyStateChanged({if($list.IsCurrentCellDirty){[void]$list.CommitEdit([Windows.Forms.DataGridViewDataErrorContexts]::Commit)}})
$list.Add_CellValueChanged({if(!$script:busy){UpdateCount}})
Arrange
UpdateCount
$form.Add_FormClosing({if($script:busy){$_.Cancel=$true}})
$scanButton.Add_Click({BusyRun {Scan}})
$copyButton.Add_Click({BusyRun {RunCopy}})
$openButton.Add_Click({if($script:lastFolder){Invoke-Item -LiteralPath $script:lastFolder}else{Alert 'لم يتم إنشاء مجلد بعد'}})
$addButton.Add_Click({
 $picker=New-Object Windows.Forms.OpenFileDialog
 $picker.Multiselect=$true
 $picker.Filter='Morabaa SQL files|*.mdf;*.ldf;*.ndf'
 if($picker.ShowDialog($form) -eq 'OK'){
  foreach($file in $picker.FileNames){AddPath $combo.Text $file 'يدوي'}
 }
 $picker.Dispose()
 UpdateCount
})
$form.Add_Shown({BusyRun {Scan}})
[void]$form.ShowDialog()
$form.Dispose()
}finally{
 if($previousDpi -ne [IntPtr]::Zero){[void][MorabaaDisplayV4]::SetThreadDpiAwarenessContext($previousDpi)}
}
'@
$ErrorActionPreference='Stop'
if($PSVersionTable.PSVersion -lt [version]'5.1'){throw 'Windows PowerShell 5.1 required'}
$me=New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if($me.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) -and [Threading.Thread]::CurrentThread.ApartmentState -eq 'STA' -and $PSVersionTable.PSEdition -eq 'Desktop'){
 & ([scriptblock]::Create($source))
}else{
 # Pass the GUI in memory to the elevated Windows PowerShell process.
 $mem=New-Object IO.MemoryStream
 $zip=New-Object IO.Compression.GZipStream($mem,[IO.Compression.CompressionMode]::Compress)
 $bytes=[Text.Encoding]::UTF8.GetBytes($source)
 $zip.Write($bytes,0,$bytes.Length)
 $zip.Dispose()
 $payload=[Convert]::ToBase64String($mem.ToArray())
 $mem.Dispose()
 $loader='$ErrorActionPreference=''Stop'';try{$m=[IO.MemoryStream]::new([Convert]::FromBase64String('''+$payload+'''));$z=[IO.Compression.GZipStream]::new($m,[IO.Compression.CompressionMode]::Decompress);$reader=[IO.StreamReader]::new($z); & ([scriptblock]::Create($reader.ReadToEnd()))}catch{Write-Host $_;Read-Host ''Press Enter''}'
 $exe="$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
 Start-Process -FilePath $exe -Verb RunAs -ArgumentList ('-NoProfile -STA -Command "'+$loader+'"')
}
}
