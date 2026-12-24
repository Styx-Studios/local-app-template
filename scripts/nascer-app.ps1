# nascer-app.ps1 - renomeia o molde local-app-template para um app novo.
#
# Uso (no repo recem-criado, ANTES do primeiro codigo):
#   powershell -File scripts/nascer-app.ps1 -Id localkeys -Name "Local Keys" -Repo Local-Keys
#
# O que faz:
#   1. Valida o id (nome maquina: minusculo, digitos e '-') e recusa colisao com pecas da suite.
#   2. Renomeia arquivos e pastas que carregam o nome do molde (apps/localapp, <id>.wxs,
#      com.<id>.app.desktop, icones, catalogo i18n).
#   3. Troca o texto de identificacao em todo arquivo de texto do repo (nunca em libs/ nem em
#      assets/craft-fonts/, que sao arvores vendored byte a byte):
#        Styx-Studios/local-app-template -> Styx-Studios/<Repo>
#        com.localapp.app            -> com.<id>.app
#        LOCALAPP                    -> <ID em maiusculas>   (env vars, <PREFIX>_TITLEBAR)
#        Local App                   -> <Name>                 (display)
#        LocalApp                    -> <Name sem espacos>     (struct, ids do WiX, chave de registro)
#        localapp                    -> <id>                   (crate, binario, prefixo das crates)
#   4. Gera GUIDs NOVOS para o MSI (UpgradeCode e Component GUIDs) - nunca reusa os do molde.
#   4b. Cria .github/workflow-exceptions.txt com as trocas de nome dos workflows (o release.sh recusa
#      app sem ele: check-workflows.py, no dev-notes).
#   5. Marca de novo como executaveis (git add --chmod=+x) os scripts que o molde tem com modo 755:
#      um repo copiado no Windows perde o modo.
#   6. Lista o que mudou e o que ainda e manual (icone, tagline, entrada no catalogo).
#
# ASCII-only de proposito: PowerShell 5.1 le .ps1 sem BOM como ANSI; acento aqui quebraria o script.
param(
  [Parameter(Mandatory = $true)][string] $Id,
  [Parameter(Mandatory = $true)][string] $Name,
  [string] $Repo = '',
  [switch] $DryRun
)
$ErrorActionPreference = 'Stop'

$Root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
if (-not (Test-Path (Join-Path $Root 'apps\localapp'))) {
  throw "Este nao parece ser o molde: $Root\apps\localapp nao existe (ja renomeado?)."
}
if ($Id -notmatch '^[a-z][a-z0-9]*(-[a-z0-9]+)*$') {
  throw "Id invalido: '$Id'. Use minusculas, digitos e '-' (ex.: localkeys, local-player)."
}
if ($Id -eq 'localapp') { throw 'O id ainda e o do molde.' }
if (-not $Name.Trim()) { throw 'Name vazio.' }
if (-not $Repo) { $Repo = $Id }
if ($Repo -notmatch '^[A-Za-z0-9._-]+$') { throw "Repo invalido: '$Repo' (so o nome, sem owner)." }

$IdUpper = ($Id.ToUpperInvariant() -replace '-', '')
$Name_ = $Name.Trim()
# CamelCase for code and installer identifiers (struct LocalApp, WiX ids, Software\Anon5T4R\LocalApp).
$NameCamel = ($Name_ -replace '[^A-Za-z0-9]', '')
# Ordered pairs (not a hashtable: PowerShell compares a hashtable's keys case-insensitively, and
# LOCALAPP and localapp are two different replacements).
$replacements = @(
  @('Styx-Studios/local-app-template', "Styx-Studios/$Repo"),
  @('Anon5T4R/local-app-template', "Styx-Studios/$Repo"),
  @('com.localapp.app', "com.$Id.app"),
  @('LOCALAPP', $IdUpper),
  @('Local App', $Name_),
  @('LocalApp', $NameCamel),
  @('localapp', $Id)
)

# ---- 1. arquivos e pastas com o nome do molde ----------------------------------------------------
function Rename-Path([string] $Relative, [string] $NewRelative) {
  $from = Join-Path $Root $Relative
  $to = Join-Path $Root $NewRelative
  if (-not (Test-Path -LiteralPath $from)) { return }
  if ($DryRun) { Write-Output "  dir/arquivo: $Relative -> $NewRelative"; return }
  New-Item -ItemType Directory -Force -Path (Split-Path -Parent $to) | Out-Null
  Move-Item -LiteralPath $from -Destination $to
  Write-Output "  dir/arquivo: $Relative -> $NewRelative"
}

New-Item -ItemType Directory -Force -Path (Join-Path $Root 'apps') | Out-Null
Rename-Path 'apps\localapp' "apps\$Id"

$moves = @(
  @('packaging\windows\localapp.wxs', "packaging\windows\$Id.wxs"),
  @('packaging\linux\com.localapp.app.desktop', "packaging\linux\com.$Id.app.desktop"),
  @('packaging\linux\com.localapp.app.metainfo.xml.in', "packaging\linux\com.$Id.app.metainfo.xml.in"),
  @('assets\app-icon\localapp.svg', "assets\app-icon\$Id.svg"),
  @('assets\app-icon\localapp-1024.png', "assets\app-icon\$Id-1024.png"),
  @('assets\app-icon\localapp.ico', "assets\app-icon\$Id.ico")
)
foreach ($move in $moves) { Rename-Path $move[0] $move[1] }

foreach ($size in @('16x16', '24x24', '32x32', '48x48', '64x64', '128x128', '256x256', '512x512')) {
  Rename-Path "assets\app-icon\hicolor\$size\apps\com.localapp.app.png" "assets\app-icon\hicolor\$size\apps\com.$Id.app.png"
}
Rename-Path 'assets\app-icon\hicolor\scalable\apps\com.localapp.app.svg' "assets\app-icon\hicolor\scalable\apps\com.$Id.app.svg"

foreach ($locale in Get-ChildItem (Join-Path $Root 'i18n\locales') -Directory) {
  Rename-Path "i18n\locales\$($locale.Name)\localapp.tsv" "i18n\locales\$($locale.Name)\$Id.tsv"
}

# ---- 2. texto de identificacao em todo arquivo de texto ------------------------------------------
# Text files without an extension that also carry the template's name.
$textNames = @('NOTICE', 'LICENSE-MIT', 'LICENSE-APACHE', 'PKGBUILD')
$textExtensions = @('.rs', '.toml', '.tsv', '.md', '.txt', '.yml', '.yaml', '.json', '.xml', '.wxs', '.ps1', '.sh', '.desktop', '.in', '.properties', '.lock')
$skip = @('libs', 'assets\craft-fonts', 'target', 'dist', 'tmp', '.git')
$changed = New-Object System.Collections.Generic.List[string]

# This script names the template on purpose (that is what it replaces), so it is left alone.
$self = 'scripts/nascer-app.ps1'
$files = Get-ChildItem -LiteralPath $Root -Recurse -File -Force | Where-Object {
  $relative = $_.FullName.Substring($Root.Length + 1).Replace('\', '/')
  $ext = $_.Extension.ToLowerInvariant()
  (($textExtensions -contains $ext) -or ($textNames -contains $_.Name)) -and
    $relative -ne $self -and
    -not ($skip | Where-Object { $relative -eq $_ -or $relative.StartsWith("$_/") })
}

foreach ($file in $files) {
  $relative = $file.FullName.Substring($Root.Length + 1)
  $bytes = [System.IO.File]::ReadAllBytes($file.FullName)
  # Keep a UTF-8 BOM where the template has one (PowerShell 5.1 needs it for non-ASCII .ps1).
  $hasBom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
  $text = [System.IO.File]::ReadAllText($file.FullName, [System.Text.Encoding]::UTF8)
  $new = $text
  foreach ($pair in $replacements) { $new = $new.Replace($pair[0], $pair[1]) }

  if ($file.Name -like '*.wxs') {
    # GUIDs novos, um por ocorrencia: UpgradeCode e cada Component identificam o produto instalado.
    $new = [regex]::Replace($new, '[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}', {
      param($m) [guid]::NewGuid().ToString().ToUpperInvariant()
    })
  }

  if ($new -ne $text) {
    $changed.Add($relative)
    if (-not $DryRun) { [System.IO.File]::WriteAllText($file.FullName, $new, (New-Object System.Text.UTF8Encoding($hasBom))) }
  }
}

# ---- 2b. o passo `xtask libs` fica so no molde --------------------------------------------------
# O molde e o unico lugar que roda os testes das crates do local-libs (`cargo xtask libs`). O app
# nascido nao herda o passo: ele pode tirar crates do craft-libs, e os testes ja rodaram no molde.
$xtaskMain = Join-Path $Root 'xtask\src\main.rs'
$xtaskLibs = Join-Path $Root 'xtask\src\libs.rs'
if (Test-Path $xtaskLibs) {
  $main = [System.IO.File]::ReadAllText($xtaskMain, [System.Text.Encoding]::UTF8)
  $new = $main
  $new = [regex]::Replace($new, '(?m)^mod libs;\r?\n', '')
  $new = [regex]::Replace($new, '(?m)^\s*Some\("libs"\) => libs::run\(\),\r?\n', '')
  $new = [regex]::Replace($new, '(?m)^\s*libs::run\(\)\?;\r?\n', '')
  $new = [regex]::Replace($new, '(?m)^  libs {2,}.*\r?\n( {18}.*\r?\n)*', '')
  $new = $new.Replace(', then `libs`', '')
  if ($new -match 'libs::|mod libs') { throw 'nascer-app: nao consegui tirar o passo libs do xtask/src/main.rs; tire a mao.' }
  if (-not $DryRun) {
    [System.IO.File]::WriteAllText($xtaskMain, $new, (New-Object System.Text.UTF8Encoding($false)))
    Remove-Item $xtaskLibs
  }
  Write-Output '  xtask: passo libs (testes do local-libs) removido; ele so roda no molde'
}
# Os locks proprios dos forks do TLS, do winit e do egui so servem aos testes deles no `xtask libs`: o app nascido
# compila os forks dentro do proprio workspace.
foreach ($fork in 'rustls-rustcrypto', 'winit', 'egui') {
  $forkLock = Join-Path $Root "libs\$fork\Cargo.lock"
  if (Test-Path $forkLock) {
    if (-not $DryRun) { Remove-Item $forkLock }
    Write-Output "  libs/$fork/Cargo.lock (so dos testes do molde) removido"
  }
}
# O ci.yml do molde tem um trecho so dele (entre os marcadores `# >>> template only` e
# `# <<< template only`): o passo que roda `cargo xtask libs`. O app nascido nao tem o comando.
$ciYml = Join-Path $Root '.github\workflows\ci.yml'
if (Test-Path $ciYml) {
  $ci = [System.IO.File]::ReadAllText($ciYml, [System.Text.Encoding]::UTF8)
  $newCi = [regex]::Replace($ci, '(?ms)^[ \t]*# >>> template only[ \t]*\r?\n.*?^[ \t]*# <<< template only[ \t]*\r?\n', '')
  if ($newCi -match 'template only|xtask libs') { throw 'nascer-app: nao consegui tirar o trecho template only do .github/workflows/ci.yml; tire a mao.' }
  if ($newCi -ne $ci) {
    if (-not $DryRun) { [System.IO.File]::WriteAllText($ciYml, $newCi, (New-Object System.Text.UTF8Encoding($false))) }
    Write-Output '  ci.yml: trecho template only (testes do local-libs, teste do release.yml) removido'
  }
}
# O teste do shell do release.yml (guard e publish) so roda no CI do molde (o job do trecho acima): o app
# nascido nao carrega o script nem as mencoes a ele, que o README.md e o AGENTS.md marcam com
# `<!-- >>> template only -->` ... `<!-- <<< template only -->`.
$wfTest = Join-Path $Root 'scripts\release-workflow-test.sh'
if (Test-Path $wfTest) {
  if (-not $DryRun) { Remove-Item $wfTest }
  Write-Output '  scripts/release-workflow-test.sh (so do CI do molde) removido'
}
foreach ($doc in @('README.md', 'AGENTS.md')) {
  $docPath = Join-Path $Root $doc
  if (-not (Test-Path $docPath)) { continue }
  $text = [System.IO.File]::ReadAllText($docPath, [System.Text.Encoding]::UTF8)
  # Os marcadores, na ordem: abre, fecha, abre, fecha... Um abre sem fecho antes do abre seguinte faria a troca
  # comer o texto entre os dois blocos.
  $marks = [regex]::Matches($text, '(?m)^<!-- (>>>|<<<) template only -->[ \t]*\r?$') | ForEach-Object { $_.Groups[1].Value }
  $expect = '>>>'
  foreach ($m in $marks) {
    if ($m -ne $expect) { throw "nascer-app: marcadores template only fora de ordem em $doc (abre sem fecho ou fecho sem abre); conserte a mao." }
    $expect = if ($m -eq '>>>') { '<<<' } else { '>>>' }
  }
  if ($expect -ne '>>>') { throw "nascer-app: marcador template only sem fecho em $doc; conserte a mao." }
  # Junto sai uma linha em branco antes do bloco, para nao sobrarem duas seguidas.
  $newText = [regex]::Replace($text, '(?ms)(^[ \t]*\r?\n)?^<!-- >>> template only -->[ \t]*\r?\n.*?^<!-- <<< template only -->[ \t]*\r?\n', '')
  if ($newText -match 'template only -->|release-workflow-test') { throw "nascer-app: nao consegui tirar o trecho template only do $doc; tire a mao." }
  if ($newText -ne $text) {
    if (-not $DryRun) { [System.IO.File]::WriteAllText($docPath, $newText, (New-Object System.Text.UTF8Encoding($false))) }
    Write-Output "  ${doc}: trecho template only removido"
  }
}

# ---- 2c. the workflow comparator's exceptions file ----------------------------------------------
# release.sh compares the app's ci.yml and release.yml with the template's (check-workflows.py, dev-notes) and
# refuses an app without .github/workflow-exceptions.txt. The app is born with it: only the renames this script
# made in the workflows, in the order the comparator applies them to the template (com.localapp.app before
# localapp). A name the comparator does not take in a subst ([A-Za-z0-9 ._-]) gets no line: the workflows then
# differ from the template there, and `check-workflows.py --write` turns that into blocks that need a reason.
$excFile = Join-Path $Root '.github\workflow-exceptions.txt'
$excLines = @(
  '# Differences from the local-app-template workflows (ci.yml, release.yml) that this app keeps on purpose.',
  '# Checked by check-workflows.py (dev-notes, Styx-Studios-Crates/scripts): any other difference is an error.',
  '# Change a workflow -> run `check-workflows.py --write <app>` and give every new block its reason.',
  '# "subst" lines rename the template''s placeholders; "extra path | reason" lists the workflows and composite',
  '# actions the template does not have; each "@@ file | reason" block is one diff hunk',
  '# ("-" template, "+" this app, " " context).',
  '',
  "subst com.localapp.app => com.$Id.app",
  "subst localapp => $Id",
  "subst LOCALAPP => $IdUpper"
)
$nameOk = $Name_ -cmatch '^[A-Za-z0-9 ._-]+$'
if ($nameOk) { $excLines += "subst Local App => $Name_" }
$excText = $excLines -join "`n"
if (Test-Path $excFile) { throw "nascer-app: $excFile already exists (the template has no such file)." }
if (-not $nameOk) {
  Write-Output ("  WARNING: the name '$Name_' has a character check-workflows.py does not take in a subst " +
    "([A-Za-z0-9 ._-]), so .github/workflow-exceptions.txt has no 'subst Local App' line. Before the first release: " +
    "python -I <dev-notes>/Styx-Studios-Crates/scripts/check-workflows.py --write <this app>, then give each new " +
    "'@@' block its reason (the name in the workflows).")
}
if (-not $DryRun) {
  New-Item -ItemType Directory -Force -Path (Split-Path -Parent $excFile) | Out-Null
  [System.IO.File]::WriteAllText($excFile, $excText + "`n", (New-Object System.Text.UTF8Encoding($false)))
}
Write-Output '  .github/workflow-exceptions.txt: created with the workflow renames (subst)'

# ---- 3. modo executavel -------------------------------------------------------------------------
$executables = @('packaging/arch/PKGBUILD', 'packaging/env.sh', 'packaging/fonts.sh', 'packaging/icons.sh',
  'packaging/linux/package.sh', 'packaging/linux/postinst.sh')
if (-not $DryRun -and (Test-Path (Join-Path $Root '.git'))) {
  foreach ($exe in $executables) {
    if (Test-Path (Join-Path $Root $exe)) { git -C $Root add --chmod=+x -- $exe | Out-Null }
  }
  Write-Output "  modo 755: $($executables -join ', ')"
}

Write-Output ''
Write-Output "$($changed.Count) arquivo(s) reescrito(s):"
$changed | ForEach-Object { Write-Output "  $_" }

Write-Output ''
Write-Output 'Ainda e manual (README.md, "Como nascer um app"):'
Write-Output '  1. icone: substituir o placeholder (assets/app-icon/README.md) e rodar packaging/icons.sh'
Write-Output '  2. tagline/descricao: apps/<id>/src/suite_entry.rs, metainfo, nfpm.yaml, PKGBUILD'
Write-Output '  3. entrada no catalogo: local-libs crates/update/src/suite.rs + SUITE, sync.ps1 -Crate update -Mode push -Dirs <worktrees dos apps>,'
Write-Output '     depois trocar o App declarado em apps/<id>/src/suite_entry.rs por craft_update::suite::<APP>'
Write-Output '  4. dependencias novas: inventario no local-deps/DEPENDENCIES.md'
Write-Output '  5. registrar o app no docs/planos/padrao-craft.md e no local-deps (dev-notes)'
Write-Output ''
Write-Output "Conferir: cargo xtask fmt; cargo build --locked; cargo xtask assets; cargo xtask layers"
