# Build an update for faro bundles: one self-extracting .exe for the microscope
# PC (no internet needed there).
#
#   double-click make-update.bat            asks for everything (Enter = default)
#   or: powershell -ExecutionPolicy Bypass -File make-update.ps1 -Lab aoki -Yes
#
# What is shipped: the code of faro and of a lab package (faro-aoki, ...), one
# commit each, without history (faro ~4 MB). Taken from
#   - GitHub (default): a branch, tag or commit of each repository
#     (-Lab aoki|pertzlab|<git URL>, -FaroRef, -LabRef; default main), or
#   - a local bundle folder (-Bundle): the commits checked out in its clones
#     (uncommitted changes are not shipped).
# The PC can be at any older version.
#
# On the PC: double-click the .exe, check the folder (default -Target, can be
# changed in the window), Update. Own files and changes are kept, see
# updater\update.ps1. Undo: update-backups\<date>\undo.bat in the bundle.
#
# The .exe also contains MinGit (git for the update, installed in the bundle's
# bin\git; ~22 MB): needed for the first update of a PC. -NoGit leaves it out.
#
# The last choices are the defaults next time (cache\make-update-last.json).
# Needs: git on PATH, 7-Zip; internet for GitHub and the MinGit download
# (both kept in cache\).
param(
    [string]$Lab = "",                          # aoki | pertzlab | <git URL of another lab package>
    [string]$FaroRef = "",                      # branch, tag or commit of faro (default main)
    [string]$LabRef = "",                       # branch, tag or commit of the lab package (default main)
    [string]$Bundle = "",                       # instead of GitHub: the commits of this local bundle
    [string]$Target = "",                       # bundle folder on the PC (default C:\<lab repo>, e.g. C:\faro-aoki)
    [string]$Name = "",                         # in the file name (default: the lab, e.g. aoki)
    [string]$Out = "",                          # output folder (default: Documents)
    [switch]$NoGit,                             # without MinGit
    [string]$GitZip = "",                       # this MinGit zip instead of the newest
    [string]$FaroUrl = "https://github.com/alandolt/faro.git",
    [switch]$Yes                                # no questions: defaults + parameters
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
$LastFile = "$Cache\make-update-last.json"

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
if (Test-Path $LastFile) { try { $last = Get-Content $LastFile -Raw | ConvertFrom-Json } catch { } }

# ---------------------------------------------------------------- 1. where the code comes from
$Source = if ($Bundle) { "bundle" } elseif ($Lab) { "github" } else {
    $def = if ($last -and $last.Source) { $last.Source } else { "github" }
    AskChoice "Code to ship:" @("github", "bundle") `
        @("from GitHub: faro + a lab package, a branch / tag / commit of each",
          "from a local bundle folder: the commits checked out in its clones") $def
}

if ($Source -eq "bundle") {
    if (-not $Bundle) {
        $found = @(Get-ChildItem $PSScriptRoot -Directory | Where-Object { Test-Path "$($_.FullName)\bundle-config.json" })
        $def = if ($last -and $last.Bundle) { $last.Bundle } elseif ($found) { $found[0].FullName } else { "" }
        if (-not $Yes -and $found) { Write-Host "`nBundles here: $(@($found | ForEach-Object { $_.Name }) -join '  ')" }
        $Bundle = Ask "Bundle folder" $def
        if (-not $Bundle) { throw "No bundle folder given" }
        if (-not [IO.Path]::IsPathRooted($Bundle)) { $Bundle = Join-Path $PSScriptRoot $Bundle }
    }
    $Bundle = [IO.Path]::GetFullPath($Bundle).TrimEnd('\')
    if (-not (Test-Path "$Bundle\bundle-config.json")) { throw "$Bundle is not a faro bundle (bundle-config.json missing)" }
    $cfg = Get-Content "$Bundle\bundle-config.json" -Raw | ConvertFrom-Json
    $LabUrl = $cfg.LabUrl
    $LabKey = if ($cfg.Lab -match '://|^git@') { Get-LabDir $LabUrl } else { $cfg.Lab }
} else {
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
}
$LabDir = Get-LabDir $LabUrl
$sameLab = $last -and $last.LabUrl -eq $LabUrl

# ---------------------------------------------------------------- 2. versions
# A shallow clone per repository in cache\repos\; fetches only the one commit.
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
$repos = @()
if ($Source -eq "bundle") {
    foreach ($d in @("faro", $LabDir)) {
        $dir = "$Bundle\$d"
        if (-not (Test-Path "$dir\.git")) { throw "$dir is not a git clone" }
        if (git -C $dir status --porcelain --untracked-files=no) {
            Write-Warning "$d has uncommitted changes: they are NOT in the update (only its commit $(git -C $dir rev-parse --short HEAD) is)"
        }
        $repos += Repo-Info $d $dir "HEAD" (git -C $dir rev-parse --abbrev-ref HEAD)
    }
} else {
    if (-not $FaroRef) { $FaroRef = Ask "`nfaro: branch, tag or commit" $(if ($last -and $last.FaroRef) { $last.FaroRef } else { "main" }) }
    if (-not $LabRef) { $LabRef = Ask "$LabDir`: branch, tag or commit" $(if ($sameLab -and $last.LabRef) { $last.LabRef } else { "main" }) }
    Write-Host ""
    $c = Get-Commit "faro" $FaroUrl $FaroRef
    $repos += Repo-Info "faro" "$Cache\repos\faro" $c $FaroRef
    $c = Get-Commit $LabDir $LabUrl $LabRef
    $repos += Repo-Info $LabDir "$Cache\repos\$LabDir" $c $LabRef
}
Write-Host "`nCode in the update:"
foreach ($r in $repos) { Write-Host ("  {0,-14} {1}  {2}  {3}" -f $r.Dir, $r.Short, $r.Date, $r.Subject) }

# ---------------------------------------------------------------- 3. target, git, output
if (-not $Target) {
    $def = if ($sameLab -and $last.Target) { $last.Target } else { "C:\$LabDir" }
    $Target = Ask "`nBundle folder on the microscope PC (default in the window; can be changed there)" $def
}
if (-not $PSBoundParameters.ContainsKey("NoGit")) {
    $def = if ($last -and $last.Git) { $last.Git } else { "include" }
    $NoGit = (AskChoice "git for the update (MinGit, installed in the bundle's bin\git):" @("include", "skip") `
        @("include  (~22 MB; needed for the first update of a PC)",
          "leave out (the PC got it with an earlier update)") $def) -eq "skip"
}
if (-not $Name) { $Name = $LabKey }
if (-not $Out) {
    $def = if ($last -and $last.Out) { $last.Out } else { [Environment]::GetFolderPath("MyDocuments") }
    $Out = Ask "`nOutput folder" $def
}

$exeName = "faro-update-$Name-$Date.exe"
Write-Host ""
Write-Host "Code from   : $(if ($Source -eq 'bundle') { $Bundle } else { 'GitHub' })"
foreach ($r in $repos) { Write-Host ("  {0,-14} {1}  ({2}, {3})" -f $r.Dir, $r.Short, $r.Branch, $r.Date) }
Write-Host "Target      : $Target"
Write-Host "git         : $(if ($NoGit) { 'left out' } else { 'MinGit included' })"
Write-Host "Output      : $Out\$exeName"
if (-not $Yes) {
    $a = Read-Host "`nBuild? [Y/n]"
    if ($a -and $a -notmatch '^[yYjJ]') { Write-Host "Cancelled."; return }
}
[IO.File]::WriteAllText($LastFile, ([ordered]@{
    Source = $Source; Bundle = $Bundle; Lab = $Lab; LabUrl = $LabUrl; FaroRef = $FaroRef; LabRef = $LabRef
    Target = $Target; Git = $(if ($NoGit) { "skip" } else { "include" }); Out = $Out
} | ConvertTo-Json), $NoBom)

# ---------------------------------------------------------------- payload
$stage = Join-Path $env:TEMP "faro-update-build-$(Get-Date -Format yyyyMMddHHmmss)"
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

    # MinGit
    $gitVersion = $null
    if (-not $NoGit) {
        if (-not $GitZip) {
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            $ProgressPreference = "SilentlyContinue"
            try {
                $rel = Invoke-RestMethod "https://api.github.com/repos/git-for-windows/git/releases/latest" -Headers @{ "User-Agent" = "faro-bundle-builder" }
                $asset = $rel.assets | Where-Object { $_.name -match '^MinGit-[\d.]+-64-bit\.zip$' } | Select-Object -First 1
                $GitZip = "$Cache\$($asset.name)"
                if (-not (Test-Path $GitZip)) {
                    Write-Host "Downloading $($asset.name) ..."
                    Invoke-WebRequest $asset.browser_download_url -OutFile "$GitZip.part" -UseBasicParsing
                    Move-Item "$GitZip.part" $GitZip -Force
                }
            } catch {
                $GitZip = (Get-ChildItem "$Cache\MinGit-*-64-bit.zip" -ErrorAction SilentlyContinue |
                    Sort-Object Name -Descending | Select-Object -First 1).FullName
                if (-not $GitZip) { throw "MinGit could not be downloaded ($_); give one with -GitZip or leave git out" }
                Write-Warning "No connection to GitHub: using $GitZip"
            }
        }
        Expand-Archive -LiteralPath $GitZip -DestinationPath "$payload\git" -Force
        $gitVersion = (& "$payload\git\cmd\git.exe" --version)
        Write-Host "MinGit: $gitVersion"
    }

    [IO.File]::WriteAllText("$payload\manifest.json", ([ordered]@{
        Format = 1; Date = $Date; Name = $Name; Target = $Target
        LabUrl = $LabUrl; LabDir = $LabDir; Git = $gitVersion; Repos = $repos
    } | ConvertTo-Json -Depth 5), $NoBom)

    # The SFX module deletes its temp folder afterwards: no read-only files
    Get-ChildItem $payload -Recurse -File | ForEach-Object { $_.IsReadOnly = $false }

    # ------------------------------------------------------------ .exe
    Push-Location $payload
    try { & $sevenZip a -t7z -mx=7 -bso0 -bsp0 "$stage\payload.7z" *; Check "7-Zip" } finally { Pop-Location }
    # 7zSD: unpack to %TEMP%, run update.cmd (through cmd.exe, quoted for paths
    # with spaces), delete the folder when the window is closed
    $config = ";!@Install@!UTF-8!`r`nTitle=`"faro update $Date`"`r`nDirectory=`"`"`r`n" +
              "RunProgram=`"cmd.exe /c \`"%%T\\update.cmd\`"`"`r`n;!@InstallEnd@!`r`n"
    New-Item -ItemType Directory -Force $Out | Out-Null
    $exe = Join-Path $Out $exeName
    $fs = [IO.File]::Create($exe)
    try {
        foreach ($part in @([IO.File]::ReadAllBytes($sfx), $NoBom.GetBytes($config), [IO.File]::ReadAllBytes("$stage\payload.7z"))) {
            $fs.Write($part, 0, $part.Length)
        }
    } finally { $fs.Close() }
} finally {
    Remove-Item $stage -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Host ("`nUpdate: {0} ({1:N1} MB)" -f $exe, ((Get-Item $exe).Length / 1MB))
Write-Host "On the microscope PC: close napari, double-click it, check the folder, Update."
