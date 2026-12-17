# DLL Aláíró (DLL Signer)

A small PowerShell script with a simple window that signs a DLL with a self-signed certificate and adds that certificate to the Windows trusted certificates. The user interface is in Hungarian.

## Run

In PowerShell:

```powershell
irm https://raw.githubusercontent.com/mykrem/dll-alairo/main/run.ps1 | iex
```

It asks for administrator rights, which are needed to install the certificate and the SDK. Consider reading [run.ps1](run.ps1) and [DllAlairo.ps1](DllAlairo.ps1) before running it.

## What it does

1. If `signtool` is missing, it downloads the Windows SDK installer from Microsoft, verifies its signature, and installs only the signing tools.
2. It creates a certificate that effectively never expires (valid until 2999) and can only be used for code signing. Its key is not exportable, and later runs reuse the same certificate. A 5-year certificate made by an earlier version is not reused; a new one is created.
3. It signs the selected DLL, modifying the original file. The timestamp is requested from DigiCert's server.
4. It adds the certificate to the local machine's `Root` and `TrustedPublisher` stores, then verifies the signature.

## Limitations

- The signature is trusted only on machines where the certificate is installed.
- Smart App Control may still block a DLL signed with a self-signed certificate. That requires a certificate from a trusted provider.

## Uninstall

In an administrator PowerShell, as the same user:

```powershell
Get-ChildItem Cert:\LocalMachine\Root, Cert:\LocalMachine\TrustedPublisher, Cert:\CurrentUser\My | Where-Object Subject -eq 'CN=DLL Aláíró (helyi)' | Remove-Item
```
