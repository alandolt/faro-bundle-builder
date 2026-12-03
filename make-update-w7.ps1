# Build a code update for the Windows 7 bundle (C:\faro-aoki-w7, made with its
# own build-bundle.ps1): one self-extracting .exe for the microscope PC.
#
#   double-click make-update-w7.bat         asks for everything (Enter = default)
#   or: powershell -ExecutionPolicy Bypass -File make-update-w7.ps1 -Yes
#
# Code only: faro and the lab package (faro-aoki, ...), one commit each from
# GitHub (default main), without history. Packages are never updated; a full
# update is not supported for Windows 7 (rebuild the bundle for that). The new
# code must not need other packages than the bundle has.
#
# The same updater as make-update.ps1 (updater\update.ps1; the manifest says
# Win7, so it looks for a Windows 7 bundle). The .exe also contains MinGit
# 2.46.2, the last Git for Windows that runs on Windows 7 (kept in cache\win7\,
# never the newest). -NoGit leaves it out.
#
# The Windows 7 PC needs PowerShell 5.1: WMF 5.1 (and .NET 4.6.2), installed by
# the bundle's 1_prerequisites.bat.
#
# The last choices are the defaults of the questions next time
# (cache\make-update-w7-last.json); -Yes ignores them.
# Needs: git on PATH, 7-Zip; internet for GitHub (and once for MinGit).
param(
    [string]$Lab = "",                          # aoki | pertzlab | <git URL of another lab package>
    [string]$FaroRef = "",                      # branch, tag or commit of faro (default main)
    [string]$LabRef = "",                       # branch, tag or commit of the lab package (default main)
    [string]$Target = "",                       # bundle folder on the PC (default C:\<lab repo>-w7)
    [string]$Name = "",                         # in the file name (default: the lab, e.g. aoki)
    [string]$Out = "",                          # output folder (default: Documents)
    [switch]$NoGit,                             # without MinGit
    [string]$GitZip = "",                       # this MinGit zip (must be 2.46 or older)
    [string]$FaroUrl = "https://github.com/pertzlab/faro.git",
    [switch]$Yes                                # no questions: parameters + built-in defaults
)
trap {
    Write-Host "`nERROR: $_" -ForegroundColor Red
    if (-not $env:FARO_BUILD_BAT -and -not $Yes) { Read-Host "Press Enter to close" | Out-Null }
    exit 1
}
function Check([string]$what) { if ($LASTEXITCODE) { throw "$what failed (exit code $LASTEXITCODE)" } }
$NoBom = New-Object Text.UTF8Encoding $false
[Console]::OutputEncoding = $NoBom          # git's output (commit subjects) as UTF-8
$Date = Get-Date -Format "yyyy-MM-dd"
$Cache = "$PSScriptRoot\cache"
$LastFile = "$Cache\make-update-w7-last.json"
# Git for Windows 2.47+ needs Windows 8.1; 2.46.2 is the last for Windows 7
$GitUrl = "https://github.com/git-for-windows/git/releases/download/v2.46.2.windows.1/MinGit-2.46.2-64-bit.zip"

$Labs = [ordered]@{
    aoki     = @{ Url = "https://github.com/alandolt/faro-aoki.git";    Label = "faro-aoki      Aoki lab" }
    pertzlab = @{ Url = "https://github.com/pertzlab/faro-pertzlab.git"; Label = "faro-pertzlab  Pertz lab" }
}

# ---------------------------------------------------------------- prompts
function Ask([string]$prompt, [string]$default) {
    if ($Yes) { return $default }
    $a = Read-Host "$prompt [$default]"
    if ([string]::IsNullOrWhiteSpace($a)) { return $default } else { return $a.Trim() }
}
function AskChoice([string]$title, [string[]]$keys, [string[]]$labels, [string]$default) {
    if ($Yes) { return $default }
    Write-Host "`n$title"
    for ($i = 0; $i -lt $keys.Count; $i++) {
        $mark = if ($keys[$i] -eq $default) { "*" } else { " " }
        Write-Host ("  {0}{1}) {2}" -f $mark, ($i + 1), $labels[$i])
    }
    while ($true) {
        $a = Read-Host "Number (Enter = *)"
        if ([string]::IsNullOrWhiteSpace($a)) { return $default }
        $n = 0
        if ([int]::TryParse($a, [ref]$n) -and $n -ge 1 -and $n -le $keys.Count) { return $keys[$n - 1] }
    }
}
function Get-LabDir([string]$url) { ($url.TrimEnd('/') -split '[/:]')[-1] -replace '\.git$', '' }

# ---------------------------------------------------------------- tools
if (-not (Get-Command git -ErrorAction SilentlyContinue)) { throw "git not found on PATH" }
$sevenZip = @((Get-Command 7z -ErrorAction SilentlyContinue).Source,
              "$env:ProgramFiles\7-Zip\7z.exe", "${env:ProgramFiles(x86)}\7-Zip\7z.exe") |
    Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
if (-not $sevenZip) { throw "7-Zip not found (https://www.7-zip.org)" }
$sfx = "$PSScriptRoot\tools\7zSD-user.sfx"
if (-not (Test-Path $sfx)) { throw "$sfx missing (see tools\README.md)" }
New-Item -ItemType Directory -Force $Cache | Out-Null
$last = $null
if (-not $Yes -and (Test-Path $LastFile)) { try { $last = Get-Content $LastFile -Raw | ConvertFrom-Json } catch { } }

Write-Host "Code update for a Windows 7 bundle (faro + the lab package from GitHub; no packages)"

# ---------------------------------------------------------------- 1. lab package
if (-not $Lab) {
    $def = if ($last -and $last.Lab) { $last.Lab } else { "aoki" }
    if ($def -match '://|^git@') { $def = "other" }
    $Lab = AskChoice "Lab package:" (@($Labs.Keys) + "other") `
        (@($Labs.Values | ForEach-Object { $_.Label }) + "another lab package (git URL)") $def
}
foreach ($k in $Labs.Keys) { if ($Lab -eq $Labs[$k].Url) { $Lab = $k } }   # known URL -> its key
if ($Labs.Contains($Lab)) { $LabUrl = $Labs[$Lab].Url; $LabKey = $Lab }
else {
    $LabUrl = if ($Lab -match '://|^git@') { $Lab } else {
        $def = if ($last -and $last.LabUrl -and -not $Labs.Contains($last.Lab)) { $last.LabUrl } else { "" }
        Ask "Git URL of the lab package" $def }
    if (-not $LabUrl) { throw "No git URL given" }
    $Lab = $LabUrl; $LabKey = Get-LabDir $LabUrl
}
$LabDir = Get-LabDir $LabUrl
$sameLab = $last -and $last.LabUrl -eq $LabUrl

# ---------------------------------------------------------------- 2. versions
# A shallow clone per repository in cache\repos\ (shared with make-update.ps1);
# fetches only the one commit.
function Get-Commit([string]$name, [string]$url, [string]$ref) {
    $dir = "$Cache\repos\$name"
    if (-not (Test-Path "$dir\.git")) {
        git init -q $dir; Check "git init"
        git -C $dir remote add origin $url
    } else { git -C $dir remote set-url origin $url }
    Write-Host "Fetching $name $ref ..."
    git -C $dir fetch -q --depth 1 --no-tags origin $ref 2>$null
    if ($LASTEXITCODE) {
        if ($ref -notmatch '^[0-9a-fA-F]{4,40}$') { throw "$name : '$ref' not found on $url (branch, tag or commit)" }
        # A short commit id: look it up in the history (no file contents), then fetch that commit
        $hist = "$Cache\repos\$name-history"
        if (-not (Test-Path "$hist\.git")) { git init -q $hist; git -C $hist remote add origin $url }
        else { git -C $hist remote set-url origin $url }
        git -C $hist fetch -q --filter=blob:none --no-tags origin "+refs/heads/*:refs/remotes/origin/*"
        Check "git fetch (history of $name)"
        $full = git -C $hist rev-parse --verify -q "$ref^{commit}"
        if (-not $full) { throw "$name : commit $ref not found on $url" }
        git -C $dir fetch -q --depth 1 --no-tags origin $full; Check "git fetch $name $full"
    }
    $commit = git -C $dir rev-parse FETCH_HEAD
    git -C $dir update-ref refs/heads/shipped $commit     # keeps it for the packing below
    return $commit
}
function Repo-Info([string]$dirName, [string]$src, [string]$commit, [string]$branch) {
    [ordered]@{
        Dir     = $dirName
        Commit  = (git -C $src rev-parse $commit)
        Short   = (git -C $src rev-parse --short $commit)
        Tree    = (git -C $src rev-parse "$commit^{tree}")
        Date    = (git -C $src log -1 --format=%cs $commit)
        Subject = (git -C $src log -1 --format=%s $commit)
        Branch  = $branch
        Pack    = ""
        Src     = $src
    }
}
if (-not $FaroRef) { $FaroRef = Ask "`nfaro: branch, tag or commit" $(if ($last -and $last.FaroRef) { $last.FaroRef } else { "main" }) }
if (-not $LabRef) { $LabRef = Ask "$LabDir`: branch, tag or commit" $(if ($sameLab -and $last.LabRef) { $last.LabRef } else { "main" }) }
Write-Host ""
$repos = @()
$c = Get-Commit "faro" $FaroUrl $FaroRef
$repos += Repo-Info "faro" "$Cache\repos\faro" $c $FaroRef
$c = Get-Commit $LabDir $LabUrl $LabRef
$repos += Repo-Info $LabDir "$Cache\repos\$LabDir" $c $LabRef
Write-Host "`nCode in the update:"
foreach ($r in $repos) { Write-Host ("  {0,-14} {1}  {2}  {3}" -f $r.Dir, $r.Short, $r.Date, $r.Subject) }

# ---------------------------------------------------------------- 3. target, git, output
if (-not $Target) {
    $def = if ($sameLab -and $last.Target) { $last.Target } else { "C:\$LabDir-w7" }
    $Target = Ask "`nBundle folder on the Windows 7 PC (default in the window; can be changed there)" $def
}
if (-not $PSBoundParameters.ContainsKey("NoGit")) {
    $def = if ($last -and $last.Git) { $last.Git } else { "include" }
    $NoGit = (AskChoice "git for the update (MinGit 2.46.2, installed in the bundle's bin\git):" @("include", "skip") `
        @("include  (needed for the first update of a PC)",
          "leave out (the PC got it with an earlier update)") $def) -eq "skip"
}
if (-not $Name) { $Name = $LabKey }
if (-not $Out) {
    $def = if ($last -and $last.Out) { $last.Out } else { [Environment]::GetFolderPath("MyDocuments") }
    $Out = Ask "`nOutput folder" $def
}

$exeName = "faro-update-$Name-w7-$Date.exe"
Write-Host ""
Write-Host "Kind        : code, Windows 7 bundle"
foreach ($r in $repos) { Write-Host ("  {0,-14} {1}  ({2}, {3})" -f $r.Dir, $r.Short, $r.Branch, $r.Date) }
Write-Host "Target      : $Target"
Write-Host "git         : $(if ($NoGit) { 'left out' } else { 'MinGit 2.46.2 included' })"
Write-Host "Output      : $Out\$exeName"
if (-not $Yes) {
    $a = Read-Host "`nBuild? [Y/n]"
    if ($a -and $a -notmatch '^[yYjJ]') { Write-Host "Cancelled."; return }
    [IO.File]::WriteAllText($LastFile, ([ordered]@{
        Lab = $Lab; LabUrl = $LabUrl; FaroRef = $FaroRef; LabRef = $LabRef
        Target = $Target; Git = $(if ($NoGit) { "skip" } else { "include" }); Out = $Out
    } | ConvertTo-Json), $NoBom)
}

# ---------------------------------------------------------------- payload
$stage = Join-Path $env:TEMP "faro-update-w7-build-$(Get-Date -Format yyyyMMddHHmmss)"
$payload = "$stage\payload"
New-Item -ItemType Directory -Force $payload | Out-Null
try {
    # Snapshots: the commit's tree as git objects (files byte for byte as in git)
    foreach ($r in $repos) {
        $snap = "$payload\snapshots\$($r.Dir)"
        New-Item -ItemType Directory -Force $snap | Out-Null
        # Through files, not a PowerShell pipe (Windows PowerShell 5.1 changes
        # the bytes passed between programs)
        $list = "$stage\$($r.Dir)-objects.txt"; $shaFile = "$stage\$($r.Dir)-pack.txt"
        $p = Start-Process git -ArgumentList "-C", "`"$($r.Src)`"", "rev-list", "--objects", $r.Tree `
            -RedirectStandardOutput $list -NoNewWindow -Wait -PassThru
        if ($p.ExitCode) { throw "git rev-list $($r.Dir) failed" }
        $p = Start-Process git -ArgumentList "-C", "`"$($r.Src)`"", "pack-objects", "-q", "`"$snap\pack`"" `
            -RedirectStandardInput $list -RedirectStandardOutput $shaFile -NoNewWindow -Wait -PassThru
        if ($p.ExitCode) { throw "git pack-objects $($r.Dir) failed" }
        $sha = [IO.File]::ReadAllText($shaFile).Trim()
        Get-ChildItem $snap -File | Where-Object { $_.Extension -notin ".pack", ".idx" } | Remove-Item -Force
        $r.Pack = "pack-$sha"
        $r.Remove("Src")
        Write-Host ("Snapshot {0}: {1:N1} MB" -f $r.Dir, ((Get-Item "$snap\pack-$sha.pack").Length / 1MB))
    }

    # Updater (Windows line endings for cmd and Windows PowerShell 5.1)
    foreach ($f in "update.ps1", "update.cmd") {
        $text = [IO.File]::ReadAllText("$PSScriptRoot\updater\$f") -replace "`r?`n", "`r`n"
        [IO.File]::WriteAllText("$payload\$f", $text, $NoBom)
    }

    # MinGit 2.46.2: a fixed version in its own cache (the newest needs Windows 8.1)
    $gitVersion = $null
    if (-not $NoGit) {
        if (-not $GitZip) {
            $GitZip = "$Cache\win7\$(Split-Path $GitUrl -Leaf)"
            if (-not (Test-Path $GitZip)) {
                New-Item -ItemType Directory -Force "$Cache\win7" | Out-Null
                Write-Host "Downloading $(Split-Path $GitUrl -Leaf) ..."
                [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
                $ProgressPreference = "SilentlyContinue"
                Invoke-WebRequest $GitUrl -OutFile "$GitZip.part" -UseBasicParsing
                Move-Item "$GitZip.part" $GitZip -Force
            }
        }
        Expand-Archive -LiteralPath $GitZip -DestinationPath "$payload\git" -Force
        $gitVersion = (& "$payload\git\cmd\git.exe" --version)
        Write-Host "MinGit: $gitVersion"
        if ($gitVersion -notmatch '(\d+)\.(\d+)' -or [int]$Matches[1] -gt 2 -or ([int]$Matches[1] -eq 2 -and [int]$Matches[2] -gt 46)) {
            throw "$gitVersion does not run on Windows 7 (2.46.x is the last): give a MinGit 2.46 zip with -GitZip"
        }
    }

    $manifest = [ordered]@{
        Format = 1; Kind = "code"; Win7 = $true; Date = $Date; Name = $Name; Target = $Target
        LabUrl = $LabUrl; LabDir = $LabDir; Git = $gitVersion; Repos = $repos
    }
    [IO.File]::WriteAllText("$payload\manifest.json", ($manifest | ConvertTo-Json -Depth 5), $NoBom)

    # The SFX module deletes its temp folder afterwards: no read-only files
    Get-ChildItem $payload -Recurse -File | ForEach-Object { $_.IsReadOnly = $false }

    # ------------------------------------------------------------ .exe
    Push-Location $payload
    try { & $sevenZip a -t7z -mx=7 -bso0 -bsp0 "$stage\payload.7z" *; Check "7-Zip" } finally { Pop-Location }
    # 7zSD: unpack to %TEMP%, run update.cmd (through cmd.exe, quoted for paths
    # with spaces), delete the folder when the window is closed
    $config = ";!@Install@!UTF-8!`r`nTitle=`"faro update $Date (Windows 7)`"`r`nDirectory=`"`"`r`n" +
              "RunProgram=`"cmd.exe /c \`"%%T\\update.cmd\`"`"`r`n;!@InstallEnd@!`r`n"
    New-Item -ItemType Directory -Force $Out | Out-Null
    $exe = Join-Path $Out $exeName
    $fs = [IO.File]::Create($exe)
    try {
        foreach ($part in @([IO.File]::ReadAllBytes($sfx), $NoBom.GetBytes($config))) { $fs.Write($part, 0, $part.Length) }
        $arc = [IO.File]::OpenRead("$stage\payload.7z")
        try { $arc.CopyTo($fs) } finally { $arc.Close() }
    } finally { $fs.Close() }
} finally {
    Remove-Item $stage -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Host ("`nUpdate: {0} ({1:N1} MB)" -f $exe, ((Get-Item $exe).Length / 1MB))
Write-Host "On the Windows 7 PC (PowerShell 5.1 needed, see 1_prerequisites.bat):"
Write-Host "close napari, double-click it, check the folder, Update."
