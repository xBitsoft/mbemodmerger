Add-Type -AssemblyName System.Reflection
$script_dir = $PSScriptRoot
if ([string]::IsNullOrEmpty($script_dir)) {
    try {
        $script_path = [System.Reflection.Assembly]::GetExecutingAssembly().Location
        if ([string]::IsNullOrEmpty($script_path) -and $MyInvocation.MyCommand.Path) {
            $script_path = $MyInvocation.MyCommand.Path
        }

        if (![string]::IsNullOrEmpty($script_path)) {
            $script_dir = Split-Path $script_path
        }
    } catch {
    }
}
if ([string]::IsNullOrEmpty($script_dir)) {
    $script_dir = [System.Environment]::CurrentDirectory
}
if ([string]::IsNullOrEmpty($script_dir)) {
    Write-Host "ERROR: Could not determine the script's directory. Aborting." -ForegroundColor Red
    Read-Host | Out-Null
    exit
}
$configPath = Join-Path $script_dir "config.ini"
$configIsValid = $false
if (Test-Path $configPath) {
    try {
        $iniLines = Get-Content $configPath -Encoding UTF8
        $iniContent = $iniLines | Where-Object { 
            -not [string]::IsNullOrWhiteSpace($_) -and -not ($_ -match '^\s*\[.+\]\s*$') 
        }
        if (-not $iniContent) {
            throw "Config file is empty."
        }
        $config = $iniContent | ConvertFrom-StringData
        if (-not $config.ContainsKey('ReloadedFolder') -or -not $config.ContainsKey('ToolsExe')) {
            throw "Config file is corrupted."
        }
        $reloaded_folder_path = $config.ReloadedFolder
        $tools_exe_path = $config.ToolsExe
        if ((Test-Path $reloaded_folder_path -PathType Container -ErrorAction SilentlyContinue) -and (Test-Path $tools_exe_path -PathType Leaf -ErrorAction SilentlyContinue)) {
            $configIsValid = $true
        } else {
            Write-Host "Paths in config file are invalid. Re-running paths setup." -ForegroundColor Yellow
            Remove-Item $configPath -Force -ErrorAction SilentlyContinue
        }
    } catch {
        Write-Host "Failed to read config file. Re-running paths setup." -ForegroundColor Yellow
        Remove-Item $configPath -Force -ErrorAction SilentlyContinue
    }
}
if (!$configIsValid) {
    Add-Type -AssemblyName System.Windows.Forms
    $reloadedDialog = New-Object System.Windows.Forms.OpenFileDialog
    $reloadedDialog.Filter = "Reloaded-II Executable (Reloaded-II.exe)|Reloaded-II.exe"
    $reloadedDialog.Title = "Select Reloaded-II.exe"
    if ($reloadedDialog.ShowDialog() -eq "OK") { 
        $reloaded_exe_path = $reloadedDialog.FileName
        $reloaded_folder_path = Split-Path -Parent $reloaded_exe_path
    } else {
        Write-Host "Reloaded-II.exe selection cancelled. Aborting." -ForegroundColor Red
        Read-Host | Out-Null
        exit
    }
    $fileDialog = New-Object System.Windows.Forms.OpenFileDialog
    $fileDialog.Filter = "Executable Files (*.exe)|*.exe"
    $fileDialog.Title = "Select MVGLToolsCLI.exe"
    if ($fileDialog.ShowDialog() -eq "OK") { $tools_exe_path = $fileDialog.FileName } else {
        Write-Host "MVGLToolsCLI.exe selection cancelled. Aborting." -ForegroundColor Red
        Read-Host | Out-Null
        exit
    }
    $configObj = [PSCustomObject]@{
        ReloadedFolder = $reloaded_folder_path
        ToolsExe       = $tools_exe_path
    }
    $escapedReloadedFolder = $configObj.ReloadedFolder -replace '\\', '\\'
    $escapedToolsExe       = $configObj.ToolsExe -replace '\\', '\\'
    $iniContent = @(
        "[Paths]"
        "ReloadedFolder=$($escapedReloadedFolder)"
        "ToolsExe=$($escapedToolsExe)"
    )
    $iniContent | Out-File $configPath -Encoding UTF8
}
if (!(Test-Path $tools_exe_path)) {
    Write-Host "ERROR: MVGLToolsCLI.exe not found at '$tools_exe_path'. Aborting." -ForegroundColor Red
    Read-Host | Out-Null
    exit
}
$mod_dir            = Join-Path $reloaded_folder_path "Mods"
$temp_dir           = Join-Path $script_dir "temp"
$basegame_dir       = Join-Path $script_dir "basegame"
$tempMergedDir      = Join-Path $script_dir "tempmerged"
$essentialDirs = @($temp_dir, $tempMergedDir) | Where-Object { $_ }
foreach ($dir in $essentialDirs) {
    if (!(Test-Path $dir)) { New-Item -ItemType Directory -Path $dir | Out-Null }
}
$appConfigPath = Join-Path $reloaded_folder_path "Apps\digimon story time stranger.exe\AppConfig.json"
if (!(Test-Path $appConfigPath)) { Write-Host "ERROR: Reloaded's AppConfig.json not found" -ForegroundColor Red; Read-Host | Out-Null; exit }
try { $appConfig = Get-Content $appConfigPath -Raw | ConvertFrom-Json }
catch { Write-Host "ERROR: Unable to read Reloaded's AppConfig.json" -ForegroundColor Red; Read-Host | Out-Null; exit }
$game_dir    = Split-Path $appConfig.AppLocation -Parent
$enabledMods = $appConfig.EnabledMods
$excludedMods = @(
    "SharedScans.Reloaded","Ryo.Reloaded","DSTS.RyoFramework",
    "DSTS.ModLoader","MVGL.FileLoader.Reloaded","DSTS.MergedMods",
    "reloaded.sharedlib.hooks","Reloaded.Memory.SigScan.ReloadedII",
    "p4gpc.inaba"
)
Write-Host "Detected game directory: $game_dir`n" -ForegroundColor Green
$textNumbers = @(0,1,2,3,4,5,7,9,10,11,30)
$gamedata_dir = Join-Path $game_dir "gamedata"
$app_mvgl   = Join-Path $gamedata_dir "app_0.dx11.mvgl"
$patch_mvgl = Join-Path $gamedata_dir "patch.dx11.mvgl"
$basePatchDataDir = Join-Path $basegame_dir "patch"
$textFolders = @(
    "patch_text00\text","patch_text01\text","patch_text02\text",
    "patch_text03\text","patch_text04\text","patch_text05\text",
    "patch_text07\text","patch_text09\text","patch_text10\text",
    "patch_text11\text","patch_text30\text"
)
if (!(Test-Path $basePatchDataDir)) {
    New-Item -ItemType Directory -Path $basePatchDataDir -Force | Out-Null
    Write-Host "Extracting base game data" -ForegroundColor White
    foreach ($file in @($app_mvgl, $patch_mvgl)) {
        if (Test-Path $file) {
            & $tools_exe_path --game=dsts --mode=unpack-mvgl --input $file --output $basePatchDataDir
        }
    }
}
foreach ($num in $textNumbers) {
    $folderName = "patch_text{0:00}" -f $num
    $outDir = Join-Path $basegame_dir $folderName
    if (!(Test-Path $outDir)) {
        $appTextFile = Join-Path $gamedata_dir ("app_text{0:00}.dx11.mvgl" -f $num)
        Write-Host ("Extracting base game text {0:00}" -f $num) -ForegroundColor White
        if (Test-Path $appTextFile) {
            New-Item -ItemType Directory -Path $outDir | Out-Null
            & $tools_exe_path --game=dsts --mode=unpack-mvgl --input $appTextFile --output $outDir
        }
        $patchTextFile = Join-Path $gamedata_dir ("patch_text{0:00}.dx11.mvgl" -f $num)
        if (Test-Path $patchTextFile) {
            & $tools_exe_path --game=dsts --mode=unpack-mvgl --input $patchTextFile --output $outDir
        }
    }
}
Write-Host "Cleaning unneeded base game files..." -ForegroundColor White
Get-ChildItem $basegame_dir | ForEach-Object {
    $name = $_.Name
    if ($name -ne "patch" -and $name -notmatch "^patch_text\d{2}$") { Remove-Item $_.FullName -Recurse -Force }
}
Get-ChildItem $basegame_dir -Directory | Where-Object { $_.Name -match "^patch_text\d{2}$" } | ForEach-Object {
    Get-ChildItem $_.FullName | Where-Object { $_.Name -ne "text" } | Remove-Item -Recurse -Force
}
if (Test-Path $basePatchDataDir) {
    Get-ChildItem $basePatchDataDir -File | Remove-Item -Force
    Get-ChildItem $basePatchDataDir -Directory | Where-Object { $_.Name -ne "data" } | Remove-Item -Recurse -Force
}
Write-Host "Cleaning temp files..." -ForegroundColor White
$tempDirsToClean = @($temp_dir, $tempMergedDir) | Where-Object { $_ }
foreach ($dir in $tempDirsToClean) {
    if (Test-Path $dir) {
        Get-ChildItem $dir -Recurse | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
    }
    if (!(Test-Path $dir)) { New-Item -ItemType Directory -Path $dir | Out-Null }
}
foreach ($folder in $textFolders) {
    $expectedPath = Join-Path (Join-Path $basegame_dir $folder) "skill_name.mbe"
    if (!(Test-Path $expectedPath -Type Leaf)) {
        Write-Host "ERROR: Some base game files are missing. Aborting." -ForegroundColor Red
        Read-Host | Out-Null
        exit
    }
}
function Parse-DstsCsvRecord {
    param(
        [Parameter(Mandatory=$true)]
        [string]$Record
    )
    $fields = @()
    $inQuotes = $false
    $currentField = ""
    $i = 0

    while ($i -lt $Record.Length) {
        $char = $Record[$i]

        if ($char -eq '"') {
            if ($inQuotes -and ($i + 1 -lt $Record.Length) -and ($Record[$i + 1] -eq '"')) {
                $currentField += '""'
                $i++
            } else {
                $inQuotes = -not $inQuotes
                $currentField += $char
            }
        } elseif ($char -eq ',' -and -not $inQuotes) {
            $fields += $currentField
            $currentField = ""
        } else {
            $currentField += $char
        }
        $i++
    }
    $fields += $currentField
    return $fields
}
$mbeModMap = @{}
foreach ($modNameRaw in $enabledMods) {
    $modName = $modNameRaw.Trim()
    if ($excludedMods -contains $modName) {
        continue 
    }
    $modFolder = Join-Path $mod_dir $modName
    if (!(Test-Path $modFolder)) { continue }
    $dstsLoaderPath = Join-Path $modFolder "dsts-loader"
    $mainDataPaths = @(
        (Join-Path $dstsLoaderPath "patch\data"),
        (Join-Path $dstsLoaderPath "app_0\data") 
    )
    foreach ($dataPath in $mainDataPaths) {
        if (Test-Path $dataPath -PathType Container) {
            $outputDirDisplay = $dataPath.Replace("$($dstsLoaderPath)\", "")
            Get-ChildItem $dataPath -Recurse -File -Include "*.mbe" | ForEach-Object {
                $relativePath = $_.FullName.Substring($dataPath.Length + 1)
                $modData = [PSCustomObject]@{
                    ModName = $modName
                    FullSourcePath = $_.FullName
                }
                if (-not $mbeModMap.ContainsKey($relativePath)) {
                    $mbeModMap.Add($relativePath, @($modData))
                } else {
                    $mbeModMap[$relativePath] += $modData
                }
            }
        }
    }
    $textDataPaths = @()
    foreach ($num in $textNumbers) {
        $patchFolderName = "patch_text{0:00}\text" -f $num
        $appFolderName = "app_text{0:00}\text" -f $num
        
        $textDataPaths += (Join-Path $dstsLoaderPath $patchFolderName)
        $textDataPaths += (Join-Path $dstsLoaderPath $appFolderName)
    }
    foreach ($textPath in $textDataPaths) {
        if (Test-Path $textPath -PathType Container) {
            $outputDirDisplay = $textPath.Replace("$($dstsLoaderPath)\", "")
            Get-ChildItem $textPath -Recurse -File -Include "*.mbe" | ForEach-Object {
                $relativePath = $_.FullName.Substring($dstsLoaderPath.Length + 1)
                $modData = [PSCustomObject]@{
                    ModName = $modName
                    FullSourcePath = $_.FullName
                }
                if (-not $mbeModMap.ContainsKey($relativePath)) {
                    $mbeModMap.Add($relativePath, @($modData))
                } else {
                    $mbeModMap[$relativePath] += $modData
                }
            }
        }
    }
}
if ($mbeModMap.Keys.Count -eq 0) {
    Write-Host "ERROR: No mods found. Aborting." -ForegroundColor Red
    Write-Host "1. Check that your mods are in Reloaded's 'Mods' folder." -ForegroundColor White
    Write-Host "2. Check that each mods folder is correctly named (for example: 'digimontimestranger.bettershop' and NOT 'Standard version-21-1-4-0-1760630875' or anything else with random numbers). This happens if you extract the mods manually! Try to drag-and-drop the mods into Reloaded instead." -ForegroundColor White
    Write-Host "3. Check that your mods are enabled in Reloaded." -ForegroundColor White
    Read-Host | Out-Null
    exit
}
Write-Host "`nFound $($mbeModMap.Keys.Count) MBE files" -ForegroundColor Green
$originalBaseCache = @{ }
$mergedRecordsCache = @{}
foreach ($mbeRelativePath in $mbeModMap.Keys) {
    $modList = $mbeModMap[$mbeRelativePath]
    $mbeName = Split-Path $mbeRelativePath -Leaf
    $mbeFolderName = $mbeName
    $relPathParent = Split-Path $mbeRelativePath -Parent
    $baseMbePath = $null
    $isTextFile = $mbeRelativePath -match "^(patch_text\d{2}\\text|app_text\d{2}\\text)\\"
    if ($isTextFile) {
        $baseMbePath = Join-Path $basegame_dir $mbeRelativePath
    } else {
        $baseMbePath = [System.IO.Path]::Combine($basegame_dir, "patch\data", $mbeName)
    }
    if (-not (Test-Path $baseMbePath -Type Leaf)) {
        Write-Host "  FATAL ERROR: Base MBE file '$mbeName' could not be found in its expected basegame location: $baseMbePath. Aborting." -ForegroundColor Red
        Write-Host "  The file was identified as being modified relative to: '$mbeRelativePath'." -ForegroundColor Red
        Read-Host | Out-Null
        exit
    }
    if (-not (Test-Path $baseMbePath -Type Leaf)) {
        Write-Host "  FATAL ERROR: Base MBE file '$mbeName' could not be found in its expected basegame location: $baseMbePath. Aborting." -ForegroundColor Red
        Read-Host | Out-Null
        exit
    }
    $targetBaseFolderParent = Join-Path $tempMergedDir $relPathParent
    $targetBaseFolder = Join-Path $targetBaseFolderParent $mbeFolderName 
    if (!(Test-Path $targetBaseFolderParent)) { 
        New-Item -ItemType Directory -Path $targetBaseFolderParent -Force | Out-Null 
    }
    if ($modList.Count -eq 1) {
        continue 
    }
    Write-Host "`nProcessing $mbeName (Conflict: $($modList.Count) mods)" -ForegroundColor Green
    if (Test-Path $baseMbePath -Type Leaf) {
        if (!(Test-Path $targetBaseFolder)) {
            Write-Host "  Extracting base game MBE :" -ForegroundColor Cyan
            & $tools_exe_path --game=dsts --mode=unpack-mbe --input $baseMbePath --output $targetBaseFolderParent
        }
    } else {
        Write-Host "  ERROR: Base game MBE file not found at $baseMbePath. Aborting." -ForegroundColor Red
        Read-Host | Out-Null
        exit
    }
    
    $modList | ForEach-Object {
        $modObject = $_ 
        $modName = $modObject.ModName
        $modSourceFile = $modObject.FullSourcePath 
        Write-Host "  Applying changes from $modName :" -ForegroundColor Cyan
        $modTempExtractDir = Join-Path $temp_dir $modName
        $modMbeExtractDir = Join-Path $modTempExtractDir $mbeFolderName
        if (Test-Path $modMbeExtractDir) { Remove-Item $modMbeExtractDir -Recurse -Force -ErrorAction SilentlyContinue }
        & $tools_exe_path --game=dsts --mode=unpack-mbe --input "$modSourceFile" --output $modTempExtractDir
        if (!(Test-Path $modMbeExtractDir)) {
            Write-Host "    ERROR: Unable to extract mod MBE $mbeName from $modName. Skipping." -ForegroundColor Red
            return 
        }
        $modCsvFiles = Get-ChildItem -Path $modMbeExtractDir -Filter *.csv -File -ErrorAction SilentlyContinue
        foreach ($modCsv in $modCsvFiles) {
            $baseCsvPath = Join-Path $targetBaseFolder $modCsv.Name 
            if (!(Test-Path $baseCsvPath)) {
                Write-Host "      ERROR: Base game CSV file $($modCsv.Name) is missing from the base game extraction ($targetBaseFolder). Aborting." -ForegroundColor Red
                Read-Host | Out-Null
                exit
            }
            if (-not $originalBaseCache.ContainsKey($baseCsvPath)) {
                $origMap = @{}
                $lines = Get-Content $baseCsvPath -Encoding UTF8 -ErrorAction SilentlyContinue
                $headerLineCache = $null
                $fullRecords = @()
                $currentRecord = $null
                for ($i = 0; $i -lt $lines.Count; $i++) {
                    $l = $lines[$i] 
                    if ($l -match '^\s*$') { continue }
                    if ($i -eq 0 -and $headerLineCache -eq $null) {
                            $firstKey = ($l -split ',', 2)[0].Trim(' "')
                            $num = 0
                            if (![double]::TryParse($firstKey, [ref]$num)) {
                                $headerLineCache = $l
                                continue
                            }
                    }
                    if ($l -match '^(\"[0-9A-Za-z_]+\"|[0-9]+)\s*,') {
                        if ($currentRecord -ne $null) {
                            $fullRecords += $currentRecord
                        }
                        $currentRecord = $l
                    } else {
                        if ($currentRecord -ne $null) {
                            $currentRecord += "`n" + $l
                        }
                    }
                }
                if ($currentRecord -ne $null) {
                    $fullRecords += $currentRecord
                }
                foreach ($record in $fullRecords) {
                    $fields = Parse-DstsCsvRecord -Record $record
                    $key = $fields[0].Trim(' "')
                    $origMap[$key] = $fields
                }
                $originalBaseCache[$baseCsvPath] = @{
                    'Header' = $headerLineCache
                    'Records' = $origMap
                }
            }
            $baseCache = $originalBaseCache[$baseCsvPath]['Records']
            $headerLine = $originalBaseCache[$baseCsvPath]['Header']
            $fileId = $mbeRelativePath + "::" + $modCsv.Name
            if (-not $mergedRecordsCache.ContainsKey($fileId)) {
                $currentMergedMap = @{}
                if ($baseCache -and $baseCache.Keys.Count -gt 0) {
                    $baseCache.GetEnumerator() | ForEach-Object { $currentMergedMap[$_.Key] = $_.Value.Clone() }
                }
                $mergedRecordsCache[$fileId] = $currentMergedMap
            } else {
                $currentMergedMap = $mergedRecordsCache[$fileId]
            }
            $modRecordsToMerge = @{}
            $modLinesRaw = Get-Content $modCsv.FullName -Encoding UTF8 -ErrorAction SilentlyContinue
            $currentModRecord = $null
            for ($mi = 0; $mi -lt $modLinesRaw.Count; $mi++) {
                $modL = $modLinesRaw[$mi]
                if ($modL -match '^\s*$') { continue }
                if ($mi -eq 0) {
                    $firstModKey = ($modL -split ',',2)[0].Trim(' "')
                    $num = 0
                    if (![double]::TryParse($firstModKey, [ref]$num)) { continue }
                }
                if ($modL -match '^(\"[0-9A-Za-z_]+\"|[0-9]+)\s*,') {
                    if ($currentModRecord -ne $null) {
                        $fields = Parse-DstsCsvRecord -Record $currentModRecord
                        $key = $fields[0].Trim(' "')
                        $modRecordsToMerge[$key] = $fields
                    }
                    $currentModRecord = $modL
                } else {
                    if ($currentModRecord -ne $null) {
                        $currentModRecord += "`n" + $modL
                    }
                }
            }
            if ($currentModRecord -ne $null) {
                $fields = Parse-DstsCsvRecord -Record $currentModRecord
                $key = $fields[0].Trim(' "')
                $modRecordsToMerge[$key] = $fields
            }
            foreach ($modKey in $modRecordsToMerge.Keys) {
                $modFields = $modRecordsToMerge[$modKey]
                if (-not $baseCache.ContainsKey($modKey)) {
                    $currentMergedMap[$modKey] = $modFields
                    continue
                }
                $baseFields = $baseCache[$modKey]
                $mergedFields = $currentMergedMap[$modKey] 
                $changesMade = $false
                $maxLength = [System.Math]::Max($modFields.Count, $baseFields.Count)
                for ($j = 0; $j -lt $maxLength; $j++) {
                    $baseField = if ($j -lt $baseFields.Count) { $baseFields[$j] } else { "" }
                    $modField = if ($j -lt $modFields.Count) { $modFields[$j] } else { "" }
                    if ($modField -ne $baseField) {
                        while ($mergedFields.Count -le $j) {
                            $mergedFields += ""
                        }
                        
                        $mergedFields[$j] = $modField
                    }
                }
            }
            $requiredFieldCount = 0
            if ($headerLine) {
                $headerFields = Parse-DstsCsvRecord -Record $headerLine
                $requiredFieldCount = $headerFields.Count
            } else {
                $currentMergedMap.GetEnumerator() | ForEach-Object {
                    if ($_.Value.Count -gt $requiredFieldCount) {
                        $requiredFieldCount = $_.Value.Count
                    }
                }
            }
            $finalLinesToWrite = @()
            if ($headerLine) { 
                $finalLinesToWrite += $headerLine 
            }
            $dataLines = @()
            $currentMergedMap.GetEnumerator() | ForEach-Object {
                $fields = $_.Value
                $key = $_.Key
                if ($fields.Count -gt 0) {
                    if ($fields.Count -gt $requiredFieldCount) {
                        $fields = $fields[0..($requiredFieldCount - 1)]
                    }
                    while ($fields.Count -lt $requiredFieldCount) {
                        $fields += ""
                    }
                    $csvLine = $fields -join ',' 
                    $dataLines += $csvLine
                }
            }
            $sortedData = $dataLines | Sort-Object {
                $k = ($_ -split ',', 2)[0].Trim(' "')
                $num = 0
                if ([double]::TryParse($k,[ref]$num)) { $num } else { $k }
            }
            $finalLinesToWrite += $sortedData
            Set-Content -Path $baseCsvPath -Value $finalLinesToWrite -Encoding UTF8 -Force | Out-Null
        }
    }
}
$mergedModName = "DSTS.MergedMods"
$mergedModPath = Join-Path $mod_dir $mergedModName 
$targetDstsLoader = Join-Path $mergedModPath "dsts-loader" 
if (Test-Path $targetDstsLoader) {
    Write-Host "`nCleaning all previous merges`n" -ForegroundColor White
    Get-ChildItem $targetDstsLoader -Recurse | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
} else {
    New-Item -ItemType Directory -Path $targetDstsLoader -Force | Out-Null
}
$mbeFoldersToRepack = Get-ChildItem $tempMergedDir -Recurse -Directory | Where-Object { $_.Name -match '\.mbe$' }
if ($mbeFoldersToRepack.Count -eq 0) {
    Write-Host "No conflicting files were found or merged." -ForegroundColor Green
} else {
    Write-Host "  Recompiling merged mods :" -ForegroundColor Cyan
    
    foreach ($folder in $mbeFoldersToRepack) {
        $folderName = $folder.Name
        $folderPath = $folder.FullName
        $parentPath = Split-Path $folderPath -Parent
        if ($parentPath -eq $tempMergedDir) {
            $relPathParent = "patch\data"
        } else {
            $relPathParent = $parentPath.Substring($tempMergedDir.Length + 1)
        }
        $finalOutputFolder = Join-Path $targetDstsLoader $relPathParent
        if (!(Test-Path $finalOutputFolder)) { New-Item -ItemType Directory -Path $finalOutputFolder -Force | Out-Null }
        $outputMbeFile = Join-Path $finalOutputFolder $folderName
        & $tools_exe_path --game=dsts --mode=pack-mbe --input $folderPath --output $outputMbeFile
        if (!(Test-Path $outputMbeFile)) {
            Write-Host "  ERROR: Failed to create $folderName. Check that MVGLToolsCLI.exe is correct. Aborting." -ForegroundColor Red
            Read-Host | Out-Null
            exit
        }
    }
    Write-Host "`nMerged Mods Compiled!" -ForegroundColor Green
}
Write-Host "`nCleaning temp files...`n" -ForegroundColor White
Remove-Item -Path $temp_dir -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item -Path $tempMergedDir -Recurse -Force -ErrorAction SilentlyContinue
Write-Host "`n----------------------------------------" -ForegroundColor White
Write-Host "`nAll done! You can now close this window." -ForegroundColor Green
Write-Host "Make sure 'Merged Mods' and all the base mods that were merged remain enabled in Reloaded-II, and that 'Merged Mods' is LAST in the list!" -ForegroundColor Cyan
Read-Host | Out-Null
