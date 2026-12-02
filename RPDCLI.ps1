# RPDCLI.ps1
# Reksadata Performance Data Collector Command Line Version - PowerShell Edition
# Version 2.5.2
#   Fix: word switches (-i, -install, -start, -stop, -clean, ...) and -d / -debug work again.
#        Arguments are read from $args (like ParamStr() in the EXE), so PowerShell no longer
#        binds them to its own common parameters (e.g. -Debug, -InformationAction).
#   Fix: every file is resolved against the current folder and logman / net are called
#        directly, so RDIPDC.xml and the .dat logs are always in the same folder.
#   Fix: SSAS instance name parsing (off-by-one dropped the first character, so the
#        default SSAS instance was never recognised).
#   Fix: <Name> element (was <n>) for the collector set and the collector.
#   Fix: success is judged by logman's exit code instead of English output text; stderr
#        is captured into the .dat log too, and logman's message is shown on failure.
#   Fix: XML is written as UTF-8 without BOM, path values are XML-escaped, UNC folders work.
#   Change: the counter list is defined once and used for <Counter> and <CounterDisplayName>.
#   Change: exit codes - 0 OK, 1 action failed, 2 invalid parameter, 3 not elevated.
# Version 2.5.1
#   Change version text from corp to name.
#   Cover SSAS 2019 counters.
#   Enable function: FileContent
#   Added -debug parameter to allow temp and report files not to be deleted for examination
# Copyright (c)2016-2020, PT. Reksa Data Indonesia (Decommisioned)
# Copyright (c)2020-2022, Arief Nugraha (Release to Public - Apache License 2.0)
# Purpose: Windows Performance Data Collector Setup, Ops and Cleaning Up
#
# Usage (from an elevated PowerShell window, in the folder where the .BLG should be written):
#   .\RPDCLI.ps1 -1          (or -i, -install, -setup, -register)
#   .\RPDCLI.ps1 -2          (or -r, -run, -start)
#   .\RPDCLI.ps1 -3          (or -s, -stop)        add -d / -debug to keep temp/report files
#   .\RPDCLI.ps1 -4          (or -c, -clean, -clear, -deregister)
#
# NOTE: there is intentionally no param() block. With one, PowerShell parses -install,
# -debug, etc. as parameter names and the documented command syntax breaks.

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# ---------------------------------------------------------------------------
# Script state and constants
# ---------------------------------------------------------------------------
$script:Version       = '2.5.2'
$script:CollectorName = 'RPDCLI'
$script:RawArgs       = @($args | ForEach-Object { [string]$_ })   # -1 arrives as Int32; normalise to text
$script:WorkDir       = (Get-Location -PSProvider FileSystem).ProviderPath

$script:SQLServerInstances  = @()
$script:OLAPServerInstances = @()
$script:SQLInstance         = '[Auto]'      # '[Auto]' or 'Default' - same meaning as the EXE
$script:IISExists           = $false

$script:TempFiles = @(
    'RDIPDC.xml', 'RDIPDC.lck', 'report.html', 'report.xml', 'report.xsl',
    'mssqlinst.dat', 'lmimp.dat', 'lmsta.dat', 'RDIPDC.log', 'lmsto.dat', 'lmdel.dat'
)

$script:BaseCountersHead = @('\.NET CLR Exceptions(*)\*', '\.NET CLR Memory(_Global_)\*')
$script:SystemCounters   = @('\Processor(*)\*', '\Processor Performance(*)\*', '\PhysicalDisk(*)\*', '\System\*', '\Process(*)\*')
$script:BaseCountersTail = @('\Network Interface(*)\*', '\Memory\*', '\Paging File\*')

$script:IisCounters = @(
    '\Active Server Pages\*', '\ASP.NET\*', '\HTTP Service\*', '\HTTP Service Request Queues(*)\*',
    '\HTTP Service Url Groups(*)\*', '\W3SVC_W3WP\*', '\WAS_W3WP\*', '\Web Service(*)\*', '\Web Service Cache\*'
)
# The EXE's "default instance" template always carries these two, with or without IIS.
$script:DefaultModeAspCounters = @('\Active Server Pages\*', '\ASP.NET\*')

$script:SqlObjects = @(
    'Wait Statistics(*)\*', 'Access Methods\*', 'Buffer Manager\*', 'Databases(*)\*',
    'Latches\*', 'Locks(_Total)\*', 'SQL Statistics\*', 'Transactions\*'
)
$script:OlapObjects = @(
    'Cache\*', 'Connection\*', 'Locks\*', 'MDX\*', 'Memory\*', 'Proc Aggregations\*',
    'Proc Indexes\*', 'Processing\*', 'Storage Engine Query\*', 'Threads\*'
)
# Default SSAS instance: the counter object name depends on the SSAS version (2008 .. 2022),
# so all of them are requested, exactly like the EXE. Missing objects are simply not collected.
$script:SsasDefaultPrefixes = @('MSAS10', 'MSAS10_50', 'MSAS11', 'MSAS12', 'MSAS13', 'MSAS14', 'MSAS15', 'MSAS16')

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
function Get-WorkPath {
    param([string]$Name)
    return (Join-Path $script:WorkDir $Name)
}

function ConvertTo-XmlText {
    param([string]$Text)
    return [System.Security.SecurityElement]::Escape($Text)
}

# Runs a native command, captures stdout + stderr, optionally saves it to a .dat log in the
# work folder (kept with -debug), and returns the real exit code.
function Invoke-NativeCommand {
    param(
        [string]$FilePath,
        [string[]]$ArgumentList,
        [string]$LogFile
    )

    $ErrorActionPreference = 'Continue'   # stderr from native tools must not become a terminating error
    $global:LASTEXITCODE = 0
    $output = @()
    $exitCode = -1
    try {
        $output = @(& $FilePath @ArgumentList 2>&1 | ForEach-Object { "$_" })
        $exitCode = $global:LASTEXITCODE
    }
    catch {
        $output = @("Failed to run ${FilePath}: $($_.Exception.Message)")
    }

    if ($LogFile) {
        try { [System.IO.File]::WriteAllLines((Get-WorkPath $LogFile), [string[]]$output) } catch { }
    }

    return [pscustomobject]@{ ExitCode = $exitCode; Output = $output }
}

function Test-IsElevated {
    $currentUser = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal   = New-Object Security.Principal.WindowsPrincipal($currentUser)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Remove-DataFiles {
    foreach ($file in $script:TempFiles) {
        $path = Get-WorkPath $file
        if (Test-Path -LiteralPath $path) {
            Remove-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
        }
    }
}

# ---------------------------------------------------------------------------
# Detection (same rules as DetectSQLServerInstancesInstalled in the EXE)
# ---------------------------------------------------------------------------
function Find-SQLServerInstances {
    Write-Host 'Checking installed SQL Instances...'

    $script:SQLInstance         = '[Auto]'
    $script:IISExists           = $false
    $script:SQLServerInstances  = @()
    $script:OLAPServerInstances = @()

    $result = Invoke-NativeCommand -FilePath 'net.exe' -ArgumentList @('start') -LogFile 'mssqlinst.dat'
    if ($result.ExitCode -ne 0) {
        Write-Host 'Failed to check services. Running with default value of SQL instance: default instance.'
        $script:SQLInstance = 'Default'
        return
    }

    Write-Host 'Analyzing running services...'
    foreach ($line in $result.Output) {
        $trimmed = $line.Trim()

        if ($trimmed -match '^SQL Server \(([^)]+)\)') {
            $name = $Matches[1]
            Write-Host "Found installed SQL Instance: $name"
            $script:SQLServerInstances += $name
        }
        elseif ($trimmed -match '^SQL Server Analysis Services \(([^)]+)\)') {
            $name = $Matches[1]
            Write-Host "Found installed OLAP Instance: $name"
            $script:OLAPServerInstances += $name
        }
        elseif ($trimmed.StartsWith('World Wide Web Publishing Service')) {
            Write-Host 'Found installed IIS Instance.'
            $script:IISExists = $true
        }
    }

    $sqlCount = $script:SQLServerInstances.Count
    if ($sqlCount -eq 1 -and $script:SQLServerInstances[0] -eq 'MSSQLSERVER') {
        Write-Host 'Found only Default SQL Instance'
        $script:SQLInstance = 'Default'
    }

    if ($sqlCount -eq 0) {
        Write-Host 'Found no SQL Instance. Dropping to default option/instance.'
        $script:SQLInstance = 'Default'
    }
    else {
        Write-Host "Total SQL Instance(s): $sqlCount"
    }

    if ($script:OLAPServerInstances.Count -eq 0) {
        Write-Host 'Found no OLAP Instance.'
    }
    else {
        Write-Host "Total OLAP Instance(s): $($script:OLAPServerInstances.Count). Set to Auto."
        $script:SQLInstance = '[Auto]'
    }

    if ($script:IISExists) {
        Write-Host 'Found IIS Instance. Set to Auto.'
        $script:SQLInstance = '[Auto]'
    }
}

# ---------------------------------------------------------------------------
# Counter list - single source of truth for <Counter> and <CounterDisplayName>
# Order matches the EXE's CreatePerfmonXML.
# ---------------------------------------------------------------------------
function Get-CounterList {
    $list = New-Object 'System.Collections.Generic.List[string]'
    $isDefault = ($script:SQLInstance -eq 'Default')

    foreach ($c in $script:BaseCountersHead) { $list.Add($c) }

    if ($isDefault) {
        foreach ($c in $script:DefaultModeAspCounters) { $list.Add($c) }
    }
    elseif ($script:IISExists) {
        foreach ($c in $script:IisCounters) { $list.Add($c) }
    }

    foreach ($c in $script:SystemCounters) { $list.Add($c) }

    $sqlInstances = if ($isDefault) { @('MSSQLSERVER') } else { @($script:SQLServerInstances) }
    foreach ($instance in $sqlInstances) {
        $prefix = if ($instance -eq 'MSSQLSERVER') { 'SQLServer' } else { 'MSSQL$' + $instance }
        foreach ($obj in $script:SqlObjects) { $list.Add('\' + $prefix + ':' + $obj) }
    }

    foreach ($olap in @($script:OLAPServerInstances)) {
        $prefixes = if ($olap -eq 'MSSQLSERVER') { $script:SsasDefaultPrefixes } else { @('MSOLAP$' + $olap) }
        foreach ($prefix in $prefixes) {
            foreach ($obj in $script:OlapObjects) { $list.Add('\' + $prefix + ':' + $obj) }
        }
    }

    foreach ($c in $script:BaseCountersTail) { $list.Add($c) }

    return ,$list.ToArray()
}

# ---------------------------------------------------------------------------
# Perfmon XML
# ---------------------------------------------------------------------------
function Get-PerfmonXml {
    param([string[]]$Counters)

    $dir     = ConvertTo-XmlText $script:WorkDir
    $name    = ConvertTo-XmlText $script:CollectorName
    $counter = ($Counters | ForEach-Object { '<Counter>' + (ConvertTo-XmlText $_) + '</Counter>' }) -join "`r`n"
    $display = ($Counters | ForEach-Object { '<CounterDisplayName>' + (ConvertTo-XmlText $_) + '</CounterDisplayName>' }) -join "`r`n"

    $xml = @"
<?xml version="1.0" encoding="UTF-8"?>
<DataCollectorSet>
<Status>1</Status>
<Duration>0</Duration>
<Description>
</Description>
<DescriptionUnresolved>
</DescriptionUnresolved>
<DisplayName>
</DisplayName>
<DisplayNameUnresolved>
</DisplayNameUnresolved>
<SchedulesEnabled>-1</SchedulesEnabled>
<LatestOutputLocation>$dir</LatestOutputLocation>
<Name>$name</Name>
<OutputLocation>$dir</OutputLocation>
<RootPath>$dir</RootPath>
<Segment>-1</Segment>
<SegmentMaxDuration>86400</SegmentMaxDuration>
<SegmentMaxSize>0</SegmentMaxSize>
<SerialNumber>1</SerialNumber>
<Server>
</Server>
<Subdirectory>
</Subdirectory>
<SubdirectoryFormat>1</SubdirectoryFormat>
<SubdirectoryFormatPattern>
</SubdirectoryFormatPattern>
<Task>
</Task>
<TaskRunAsSelf>0</TaskRunAsSelf>
<TaskArguments>
</TaskArguments>
<TaskUserTextArguments>
</TaskUserTextArguments>
<UserAccount>SYSTEM</UserAccount>
<Security>O:BAG:S-1-5-21-2952966170-3714788709-2525979044-513D:AI(A;;FA;;;SY)(A;;FA;;;BA)(A;;FR;;;LU)(A;;0x1301ff;;;S-1-5-80-2661322625-712705077-2999183737-3043590567-590698655)(A;ID;FA;;;SY)(A;ID;FA;;;BA)(A;ID;0x1200ab;;;LU)(A;ID;FR;;;AU)(A;ID;FR;;;LS)(A;ID;FR;;;NS)</Security>
<StopOnCompletion>0</StopOnCompletion>
<PerformanceCounterDataCollector>
<DataCollectorType>0</DataCollectorType>
<Name>HealthCheck</Name>
<FileName>RDIPDC</FileName>
<FileNameFormat>3</FileNameFormat>
<FileNameFormatPattern>\_yyyyMMdd\_HHmm</FileNameFormatPattern>
<LogAppend>0</LogAppend>
<LogCircular>0</LogCircular>
<LogOverwrite>-1</LogOverwrite>
<LatestOutputLocation>$dir\AAA1.blg</LatestOutputLocation>
<DataSourceName>
</DataSourceName>
<SampleInterval>15</SampleInterval>
<SegmentMaxRecords>0</SegmentMaxRecords>
<LogFileFormat>3</LogFileFormat>
$counter
$display
</PerformanceCounterDataCollector>
<Schedule>
	<StartDate>8/17/2014</StartDate>
	<EndDate>
	</EndDate>
	<StartTime>
	</StartTime>
	<Days>127</Days>
</Schedule>
<Schedule>
	<StartDate>8/17/2014</StartDate>
	<EndDate>
	</EndDate>
	<StartTime>12:00:00 PM</StartTime>
	<Days>127</Days>
</Schedule>
<DataManager>
	<Enabled>-1</Enabled>
	<CheckBeforeRunning>-1</CheckBeforeRunning>
	<MinFreeDisk>0</MinFreeDisk>
	<MaxSize>3000</MaxSize>
	<MaxFolderCount>0</MaxFolderCount>
	<ResourcePolicy>1</ResourcePolicy>
	<ReportFileName>report.html</ReportFileName>
	<RuleTargetFileName>report.xml</RuleTargetFileName>
	<EventsFileName>
	</EventsFileName>
	<FolderAction>
		<Size>3000</Size>
		<Age>21</Age>
		<Actions>18</Actions>
		<SendCabTo>
		</SendCabTo>
	</FolderAction>
</DataManager>
</DataCollectorSet>
"@

    # Normalise to CRLF regardless of how this .ps1 was checked out (LF vs CRLF).
    return (($xml -replace "`r`n", "`n") -replace "`n", "`r`n") + "`r`n"
}

function New-PerfmonXML {
    try {
        $xml = Get-PerfmonXml -Counters (Get-CounterList)
        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllText((Get-WorkPath 'RDIPDC.xml'), $xml, $utf8NoBom)
        return $true
    }
    catch {
        Write-Host "Write file error: XML - $($_.Exception.Message)"
        return $false
    }
}

# ---------------------------------------------------------------------------
# logman lifecycle
# ---------------------------------------------------------------------------
function Invoke-LogmanStep {
    param(
        [string[]]$Arguments,
        [string]$LogFile,
        [string[]]$SuccessMessage,
        [string[]]$FailureMessage
    )

    $result = Invoke-NativeCommand -FilePath 'logman.exe' -ArgumentList $Arguments -LogFile $LogFile
    if ($result.ExitCode -eq 0) {
        foreach ($m in $SuccessMessage) { Write-Host $m }
        return $true
    }

    foreach ($m in $FailureMessage) { Write-Host $m }
    Write-Host ('logman exit code: 0x{0:X8}' -f $result.ExitCode)
    foreach ($l in $result.Output) {
        if ($l.Trim()) { Write-Host "  logman: $($l.Trim())" }
    }
    return $false
}

function Register-PerfmonXML {
    return Invoke-LogmanStep -Arguments @('import', '-n', $script:CollectorName, '-xml', (Get-WorkPath 'RDIPDC.xml')) `
        -LogFile 'lmimp.dat' `
        -SuccessMessage @('Collector created.', 'Run with -2 or -start as parameter to start data collection process.') `
        -FailureMessage @('Collector creation failed. Enable debug mode and check the error message on lmimp.dat.')
}

function Start-PerfmonXML {
    return Invoke-LogmanStep -Arguments @('start', $script:CollectorName) `
        -LogFile 'lmsta.dat' `
        -SuccessMessage @('Collector started.', 'Run with -3 or -stop as parameter to later stop data collection process.') `
        -FailureMessage @('Collector starting failed.', 'Please ensure collection already registered.',
                          'Enable debug mode and check the error message on lmsta.dat.')
}

function Stop-PerfmonXML {
    return Invoke-LogmanStep -Arguments @('stop', $script:CollectorName) `
        -LogFile 'lmsto.dat' `
        -SuccessMessage @('Collector stopped.', 'Run with -4 or -clean as parameter to remove collector.') `
        -FailureMessage @('Collector stopping failed.', 'Please ensure collection already registered and started.',
                          'Enable debug mode and check the error message on lmsto.dat.')
}

function Remove-PerfmonXML {
    return Invoke-LogmanStep -Arguments @('delete', $script:CollectorName) `
        -LogFile 'lmdel.dat' `
        -SuccessMessage @('Collector removed.', 'Run with -1 or -install as parameter to reinstall collector.') `
        -FailureMessage @('Collector removal failed.', 'Please ensure collection exists and on stopped condition.',
                          'Enable debug mode and check the error message on lmdel.dat.')
}

# ---------------------------------------------------------------------------
# Main - mirrors the EXE's main block
# ---------------------------------------------------------------------------
function Main {
    $action    = if ($script:RawArgs.Count -gt 0) { $script:RawArgs[0] } else { '' }
    $keepFiles = ($script:RawArgs.Count -gt 1) -and ($script:RawArgs[1] -in @('-d', '-debug'))

    $arch = if ([Environment]::Is64BitOperatingSystem) { 'X64' } else { 'X86' }
    Write-Host "RPDC CLI v$($script:Version)/$arch - Copyright (c)2016-2022, Arief Nugraha"
    Write-Host ''
    Remove-DataFiles

    if ([string]::IsNullOrEmpty($action)) {
        Write-Host 'Valid parameters:'
        Write-Host '  -i, -install, -1 : Install/setup/register RPDC Performance Data Collector'
        Write-Host '  -r, -start  , -2 : Run/start RPDC Performance Data Collector'
        Write-Host '  -s, -stop   , -3 : Stop RPDC Performance Data Collector'
        Write-Host '  -c, -clean  , -4 : Clean up/deregister any RPDC Performance Data Collector'
        Write-Host '  -d, -debug       : (2nd parameter) keep temp and report files for examination'
        return 0
    }

    if (-not (Test-IsElevated)) {
        Write-Host 'Not started in Elevated mode. Tool cannot run any further.'
        Write-Host 'Please run from a PowerShell window in Elevated mode and try again...'
        return 3
    }

    $valid = $false
    $ok    = $true

    if ($action -in @('-1', '-i', '-install', '-setup', '-register')) {
        $valid = $true
        Find-SQLServerInstances
        Write-Host 'Registering RPDC Performance Data Collector...'
        $ok = (New-PerfmonXML) -and (Register-PerfmonXML)
    }
    elseif ($action -in @('-2', '-r', '-run', '-start')) {
        $valid = $true
        Write-Host 'Starting RPDC Performance Data Collector...'
        $ok = Start-PerfmonXML
    }
    elseif ($action -in @('-3', '-s', '-stop')) {
        $valid = $true
        Write-Host 'Stopping RPDC Performance Data Collector...'
        $ok = Stop-PerfmonXML
    }
    elseif ($action -in @('-4', '-c', '-clear', '-clean', '-deregister')) {
        $valid = $true
        Write-Host 'Cleaning up RPDC Performance Data Collector...'
        $ok = Remove-PerfmonXML
    }

    if (-not $keepFiles) {
        Remove-DataFiles
    }

    if (-not $valid) {
        Write-Host "$action is not a valid parameter"
    }

    Write-Host ''
    Write-Host 'Program exit!'

    if (-not $valid) { return 2 }
    if (-not $ok)    { return 1 }
    return 0
}

# Run only when executed, not when dot-sourced (lets you load the functions for testing).
if ($MyInvocation.InvocationName -ne '.') {
    try {
        $exitCode = Main
    }
    catch {
        Write-Host "Unexpected error: $($_.Exception.Message)"
        $exitCode = 1
    }
    exit $exitCode
}
