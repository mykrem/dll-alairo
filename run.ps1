# Launcher: irm https://raw.githubusercontent.com/mykrem/dll-alairo/main/run.ps1 | iex
# ASCII only on purpose: Windows PowerShell 5.1 would garble accents or a BOM here.
& {
    $ErrorActionPreference = 'Stop'
    $base = 'https://raw.githubusercontent.com/mykrem/dll-alairo/main'
    $tls = '[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072'
    Invoke-Expression $tls

    $principal = New-Object Security.Principal.WindowsPrincipal ([Security.Principal.WindowsIdentity]::GetCurrent())
    if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        # Trusting the certificate and installing the SDK need administrator rights.
        Start-Process "$env:WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe" -Verb RunAs -ArgumentList (
            "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -Command `"$tls; irm $base/run.ps1 | iex`"")
        return
    }

    # Decode as UTF-8 explicitly and drop the BOM. Nothing is written to disk.
    $client = New-Object Net.WebClient
    $text = [Text.Encoding]::UTF8.GetString($client.DownloadData("$base/DllAlairo.ps1")).TrimStart([char]0xFEFF)
    & ([scriptblock]::Create($text))
}
