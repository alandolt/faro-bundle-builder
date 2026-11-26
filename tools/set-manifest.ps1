# Embeds an asInvoker manifest into an SFX module, so Windows does not ask for
# admin rights (its installer detection triggers on "Setup" in the version info).
# Run on the bare .sfx, before the config and the archive are appended.
param([Parameter(Mandatory)][string]$In, [Parameter(Mandatory)][string]$Out)
$ErrorActionPreference = "Stop"
$manifest = @'
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<assembly xmlns="urn:schemas-microsoft-com:asm.v1" manifestVersion="1.0">
  <trustInfo xmlns="urn:schemas-microsoft-com:asm.v3">
    <security><requestedPrivileges>
      <requestedExecutionLevel level="asInvoker" uiAccess="false"/>
    </requestedPrivileges></security>
  </trustInfo>
  <compatibility xmlns="urn:schemas-microsoft-com:compatibility.v1">
    <application>
      <supportedOS Id="{8e0f7a12-bfb3-4fe8-b9a5-48fd50a15a9a}"/>
    </application>
  </compatibility>
</assembly>
'@
Add-Type -Namespace Win32 -Name Res -MemberDefinition @'
[DllImport("kernel32.dll", SetLastError=true, CharSet=CharSet.Unicode)]
public static extern IntPtr BeginUpdateResource(string file, bool deleteExisting);
[DllImport("kernel32.dll", SetLastError=true)]
public static extern bool UpdateResource(IntPtr h, IntPtr type, IntPtr name, ushort lang, byte[] data, uint size);
[DllImport("kernel32.dll", SetLastError=true)]
public static extern bool EndUpdateResource(IntPtr h, bool discard);
'@
Copy-Item $In $Out -Force
$bytes = [Text.Encoding]::UTF8.GetBytes($manifest)
$h = [Win32.Res]::BeginUpdateResource($Out, $false)
if ($h -eq [IntPtr]::Zero) { throw "BeginUpdateResource failed: $([Runtime.InteropServices.Marshal]::GetLastWin32Error())" }
# RT_MANIFEST = 24, resource id 1 (CREATEPROCESS_MANIFEST_RESOURCE_ID), language neutral
if (-not [Win32.Res]::UpdateResource($h, [IntPtr]24, [IntPtr]1, 0, $bytes, $bytes.Length)) {
    [Win32.Res]::EndUpdateResource($h, $true) | Out-Null
    throw "UpdateResource failed: $([Runtime.InteropServices.Marshal]::GetLastWin32Error())"
}
if (-not [Win32.Res]::EndUpdateResource($h, $false)) { throw "EndUpdateResource failed" }
Write-Host "Manifest (asInvoker) written to $Out"
