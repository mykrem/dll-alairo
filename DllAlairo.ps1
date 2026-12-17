# DLL Aláíró: telepíti a Windows SDK aláíró eszközeit (ha hiányoznak), aláírja a kiválasztott
# DLL-t egy saját tanúsítvánnyal, és a tanúsítványt felveszi a Windows megbízható tanúsítványai közé.
$ErrorActionPreference = 'Stop'

$CertName = 'DLL Aláíró (helyi)'
$SdkUrl = 'https://go.microsoft.com/fwlink/?linkid=2286561'   # a Microsoft állandó hivatkozása
$TimestampUrl = 'http://timestamp.digicert.com'

function Write-Log([string]$Text) {
    if ($script:LogBox) {
        $script:LogBox.AppendText($Text + "`r`n")
        [Windows.Forms.Application]::DoEvents()
    } else { Write-Host $Text }
}

function Find-SignTool {
    $key = 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows Kits\Installed Roots'
    $root = (Get-ItemProperty $key -ErrorAction SilentlyContinue).KitsRoot10
    if (-not $root) { $root = "${env:ProgramFiles(x86)}\Windows Kits\10" }
    Get-ChildItem (Join-Path $root 'bin') -Directory -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -match '^\d+(\.\d+){3}$' -and (Test-Path -LiteralPath "$($_.FullName)\x64\signtool.exe") } |
        Sort-Object { [version]$_.Name } -Descending |
        Select-Object -First 1 | ForEach-Object { "$($_.FullName)\x64\signtool.exe" }
}

function Install-Sdk {
    $dir = Join-Path $env:TEMP ('DllAlairo-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory $dir | Out-Null
    $setup = Join-Path $dir 'winsdksetup.exe'
    $lock = $null
    try {
        Write-Log 'Windows SDK telepítő letöltése a Microsofttól...'
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $ProgressPreference = 'SilentlyContinue'
        Invoke-WebRequest $SdkUrl -OutFile $setup -UseBasicParsing

        # A nyitva tartott fájlt más program nem tudja kicserélni az ellenőrzés és az indítás között.
        $lock = [IO.File]::Open($setup, 'Open', 'Read', 'Read')
        $signature = Get-AuthenticodeSignature -LiteralPath $setup
        if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notmatch 'O=Microsoft Corporation') {
            throw 'A letöltött SDK telepítőn nincs érvényes Microsoft-aláírás, ezért nem indítom el.'
        }

        Write-Log 'Windows SDK aláíró eszközeinek telepítése, ez pár percig tarthat...'
        $process = Start-Process $setup '/features OptionId.SigningTools /quiet /norestart /ceip off' -PassThru
        $null = $process.Handle   # enélkül az ExitCode üres maradna
        while (-not $process.HasExited) {
            if ($script:LogBox) { [Windows.Forms.Application]::DoEvents() }
            Start-Sleep -Milliseconds 100
        }
        if ($process.ExitCode -notin 0, 3010) { throw "Az SDK telepítése nem sikerült (hibakód: $($process.ExitCode))." }
    } finally {
        if ($lock) { $lock.Dispose() }
        Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Get-SigningCertificate {
    $cert = Get-ChildItem Cert:\CurrentUser\My |
        Where-Object { $_.Subject -eq "CN=$CertName" -and $_.HasPrivateKey -and $_.NotAfter.Year -ge 2999 } |
        Sort-Object NotAfter -Descending | Select-Object -First 1
    if ($cert) { Write-Log "Meglévő tanúsítvány használata: $($cert.Thumbprint)"; return $cert }

    # Gyakorlatilag lejárat nélküli; a signtool a 3000 utáni lejáratot már nem fogadja el.
    # Csak kódaláírásra jó, nem hitelesíthet weboldalt vagy más tanúsítványt; a kulcsa nem exportálható.
    $cert = New-SelfSignedCertificate -Subject "CN=$CertName" -FriendlyName $CertName -Type Custom `
        -KeyUsage DigitalSignature -KeyAlgorithm RSA -KeyLength 3072 -KeyExportPolicy NonExportable `
        -TextExtension '2.5.29.37={text}1.3.6.1.5.5.7.3.3', '2.5.29.19={text}ca=false' `
        -NotAfter ([datetime]"2999-12-30") -CertStoreLocation Cert:\CurrentUser\My
    Write-Log "Új tanúsítvány létrehozva: $($cert.Thumbprint)"
    $cert
}

function Invoke-SignTool([string]$Tool, [string[]]$Arguments) {
    $ErrorActionPreference = 'Continue'   # a signtool hibakimenete ne szakítsa meg a szkriptet
    & $Tool $Arguments 2>&1 | ForEach-Object {
        # Az üres hibasorokat a PowerShell 5.1 kivételnévként írná ki.
        $line = if ($_ -is [Management.Automation.ErrorRecord]) { $_.Exception.Message } else { "$_" }
        if ($line.Trim() -and $line -ne "System.Management.Automation.RemoteException") { Write-Log "  $($line.Trim())" }
    }
    $script:SignToolExit = $LASTEXITCODE
}

function Add-Signature([string]$Tool, [string]$Dll, [string]$Thumbprint) {
    Write-Log 'DLL aláírása...'
    $common = 'sign', '/fd', 'SHA256', '/s', 'My', '/sha1', $Thumbprint
    Invoke-SignTool $Tool ($common + '/tr', $TimestampUrl, '/td', 'SHA256', $Dll)
    if ($script:SignToolExit -eq 0) { return }

    Write-Log 'Időbélyeggel nem sikerült, újrapróbálom időbélyeg nélkül...'
    Invoke-SignTool $Tool ($common + $Dll)
    if ($script:SignToolExit -ne 0) {
        throw 'Az aláírás nem sikerült. Lehet, hogy a fájl írásvédett, vagy egy program éppen használja.'
    }
    Write-Log 'Időbélyeg nélkül aláírva. A tanúsítvány nem jár le, így az aláírás is érvényes marad.'
}

function Add-TrustedCertificate($Cert) {
    Write-Log 'Tanúsítvány hozzáadása a Windowshoz...'
    foreach ($name in 'Root', 'TrustedPublisher') {
        $store = New-Object Security.Cryptography.X509Certificates.X509Store $name, 'LocalMachine'
        $store.Open('ReadWrite')
        # A RawData csak a nyilvános részt tartalmazza, a titkos kulcs nem kerül át.
        try { $store.Add((New-Object Security.Cryptography.X509Certificates.X509Certificate2 (, $Cert.RawData))) }
        finally { $store.Close() }
    }
}

function Invoke-Signing([string]$Dll) {
    $tool = Find-SignTool
    if (-not $tool) {
        Install-Sdk
        $tool = Find-SignTool
        if (-not $tool) { throw 'Az SDK telepítése lefutott, de a signtool.exe nem található.' }
    }
    Write-Log "signtool: $tool"
    $cert = Get-SigningCertificate
    Add-Signature $tool $Dll $cert.Thumbprint
    Add-TrustedCertificate $cert
    Write-Log 'Aláírás ellenőrzése...'
    Invoke-SignTool $tool ('verify', '/pa', $Dll)
    if ($script:SignToolExit -ne 0) { throw 'Az aláírás ellenőrzése nem sikerült. Részletek a naplóban.' }
    Write-Log 'Kész.'
}

function Test-SmartAppControl {
    $policy = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\CI\Policy' -ErrorAction SilentlyContinue
    $policy.VerifiedAndReputablePolicyState -eq 1
}

function New-MainForm {
    Add-Type -AssemblyName System.Windows.Forms, System.Drawing
    [Windows.Forms.Application]::EnableVisualStyles()
    $script:Busy = $false

    $script:Form = New-Object Windows.Forms.Form -Property @{
        Text = 'DLL Aláíró'; ClientSize = '560,350'; MinimumSize = '460,320'
        StartPosition = 'CenterScreen'; Font = New-Object Drawing.Font 'Segoe UI', 9
    }
    $label = New-Object Windows.Forms.Label -Property @{ Text = 'Aláírandó DLL:'; Location = '12,12'; AutoSize = $true }
    $script:PathBox = New-Object Windows.Forms.TextBox -Property @{
        Location = '12,34'; Size = '430,23'; ReadOnly = $true; Anchor = 'Top,Left,Right' }
    $script:BrowseButton = New-Object Windows.Forms.Button -Property @{
        Text = 'Tallózás...'; Location = '450,33'; Size = '98,25'; Anchor = 'Top,Right' }
    $sdk = New-Object Windows.Forms.Label -Property @{ Location = '12,68'; Size = '536,20'; Anchor = 'Top,Left,Right' }
    $sdk.Text = if (Find-SignTool) { 'Windows SDK: telepítve' } else { 'Windows SDK: nincs telepítve, aláíráskor letöltődik' }
    $script:SignButton = New-Object Windows.Forms.Button -Property @{
        Text = 'Aláírás és tanúsítvány telepítése'; Location = '12,94'; Size = '536,34'; Enabled = $false; Anchor = 'Top,Left,Right' }
    $script:LogBox = New-Object Windows.Forms.TextBox -Property @{
        Location = '12,140'; Size = '536,198'; Multiline = $true; ReadOnly = $true; ScrollBars = 'Vertical'
        BackColor = 'Window'; Anchor = 'Top,Bottom,Left,Right' }
    $script:Form.Controls.AddRange(@($label, $script:PathBox, $script:BrowseButton, $sdk, $script:SignButton, $script:LogBox))

    if (Test-SmartAppControl) {
        $script:LogBox.Text = "Figyelem: a Smart App Control be van kapcsolva. Az a saját tanúsítvánnyal aláírt DLL-t is letilthatja.`r`n"
    }

    $script:BrowseButton.Add_Click({
        $dialog = New-Object Windows.Forms.OpenFileDialog -Property @{ Filter = 'DLL fájlok (*.dll)|*.dll'; Title = 'DLL kiválasztása' }
        if ($dialog.ShowDialog($script:Form) -eq 'OK') {
            $script:PathBox.Text = $dialog.FileName
            $script:SignButton.Enabled = $true
        }
    })

    $script:SignButton.Add_Click({
        $dll = $script:PathBox.Text
        $script:Busy = $true
        $script:BrowseButton.Enabled = $script:SignButton.Enabled = $false
        try {
            $signer = (Get-AuthenticodeSignature -LiteralPath $dll).SignerCertificate.Subject
            if ($signer -and $signer -ne "CN=$CertName") {
                $answer = [Windows.Forms.MessageBox]::Show($script:Form,
                    "Ez a DLL már alá van írva:`n`n$signer`n`nAz új aláírás lecseréli a régit. Folytatod?",
                    'DLL Aláíró', 'YesNo', 'Warning', 'Button2')
                if ($answer -ne 'Yes') { return }
            }
            Invoke-Signing $dll
            [void][Windows.Forms.MessageBox]::Show($script:Form, 'A DLL alá van írva, a tanúsítvány telepítve.', 'DLL Aláíró', 'OK', 'Information')
        } catch {
            Write-Log "HIBA: $($_.Exception.Message)"
            [void][Windows.Forms.MessageBox]::Show($script:Form, $_.Exception.Message, 'DLL Aláíró', 'OK', 'Error')
        } finally {
            $script:Busy = $false
            $script:BrowseButton.Enabled = $script:SignButton.Enabled = $true
        }
    })

    $script:Form.Add_FormClosing({ if ($script:Busy) { $_.Cancel = $true } })
}

if ($MyInvocation.InvocationName -eq '.') { return }   # betöltés teszteléshez, ablak nélkül

$principal = New-Object Security.Principal.WindowsPrincipal ([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    # A tanúsítvány és az SDK telepítéséhez rendszergazdai jog kell.
    Start-Process "$env:WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe" -Verb RunAs `
        -ArgumentList "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$PSCommandPath`""
    return
}

New-MainForm
[void]$script:Form.ShowDialog()
