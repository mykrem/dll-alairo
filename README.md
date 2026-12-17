# DLL Aláíró

Egyszerű ablakos PowerShell-szkript, amely saját tanúsítvánnyal aláír egy DLL-t, és a tanúsítványt felveszi a Windows megbízható tanúsítványai közé.

## Indítás

PowerShellben:

```powershell
irm https://raw.githubusercontent.com/mykrem/dll-alairo/main/run.ps1 | iex
```

Rendszergazdai jogot kér, mert a tanúsítvány és az SDK telepítéséhez az kell. Futtatás előtt érdemes elolvasni a [run.ps1](run.ps1) és a [DllAlairo.ps1](DllAlairo.ps1) fájlt.

## Mit csinál?

1. Ha nincs `signtool`, letölti a Windows SDK telepítőjét a Microsofttól, ellenőrzi az aláírását, és csak az aláíró eszközöket telepíti.
2. Létrehoz egy 5 évig érvényes, csak kódaláírásra használható tanúsítványt. A kulcsa nem exportálható, és a következő futtatáskor újra ezt használja.
3. Aláírja a kiválasztott DLL-t. Az eredeti fájlt módosítja. Az időbélyeget a DigiCert szerverétől kéri.
4. Felveszi a tanúsítványt a helyi gép `Root` és `TrustedPublisher` tárolójába, majd ellenőrzi az aláírást.

## Korlátok

- Csak azon a gépen megbízható az aláírás, ahol a tanúsítvány telepítve van.
- A Smart App Control a saját tanúsítvánnyal aláírt DLL-t továbbra is letilthatja. Ahhoz megbízható kiadótól származó tanúsítvány kell.

## Eltávolítás

Rendszergazdai PowerShellben, ugyanazzal a felhasználóval:

```powershell
Get-ChildItem Cert:\LocalMachine\Root, Cert:\LocalMachine\TrustedPublisher, Cert:\CurrentUser\My | Where-Object Subject -eq 'CN=DLL Aláíró (helyi)' | Remove-Item
```
