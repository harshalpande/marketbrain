#requires -Version 7.2
param([string]$ResultPath = (Join-Path 'C:\MarketBrainData\Review' ('daily-chunks-'+[guid]::NewGuid()+'.json')),
      [ValidateSet('Observe')][string]$Mode='Observe', [string]$TradingDate='2026-12-23',
      [switch]$CurrentUniverse)
$ErrorActionPreference='Stop'
if ($TradingDate -cnotmatch '^\d{4}-\d{2}-\d{2}$') { throw 'Expected yyyy-MM-dd' }
$id=[guid]::NewGuid().ToString('N')
$dir=Join-Path $env:TEMP "mb-chunk-$id"
$remote="/tmp/mb-chunk-$id"
$r=@{passed=$false;ordersEnabled=$false;stage='identity'}
$cid=$null
try{
 $container=@(docker.exe ps -q --filter 'label=com.docker.compose.service=marketbrain-service')
 if($LASTEXITCODE -ne 0 -or $container.Count -ne 1 -or $container[0] -cnotmatch '^[a-f0-9]{12}$'){throw 'CONTAINER_IDENTITY'}
 $cid=$container[0]
 $r.tradingDate=$TradingDate
 $null=New-Item -ItemType Directory $dir
 [IO.File]::WriteAllText((Join-Path $dir 'ChunkCheck.java'),@'
import java.sql.*;
public class ChunkCheck {
 public static void main(String[] args) throws Exception {
  String query="""
    SELECT json_build_object('runId', j.id, 'status',j.status,'targetDate',j.requested_to,
      'memberCount',(SELECT count(*) FROM universe_snapshot_member m
                     WHERE m.snapshot_id=j.universe_snapshot_id AND m.match_status='MATCHED'),
      'targetDateCandleCount',(SELECT count(DISTINCT m.instrument_id) FROM universe_snapshot_member m
        JOIN market_candle bar ON bar.instrument_id=m.instrument_id AND bar.is_complete AND bar.interval_code='days:1'
          AND bar.opened_at >= (j.requested_to::timestamp AT TIME ZONE 'Asia/Kolkata')
          AND bar.opened_at < ((j.requested_to+1)::timestamp AT TIME ZONE 'Asia/Kolkata')
        JOIN market_data_source src ON src.id=bar.source_id AND src.code='UPSTOX'
        WHERE m.snapshot_id=j.universe_snapshot_id AND m.match_status='MATCHED'),
      'failedChunks',count(*) FILTER(WHERE c.status='FAILED'),'rejectedRows',coalesce(sum(c.rejected_rows),0),
      'completed',count(*) FILTER(WHERE c.status='COMPLETED'),
      'total',count(c.id),'issues',coalesce(json_agg(json_build_object('symbol',c.source_symbol,'key',c.provider_instrument_key,
      'status',c.status,'attempts',c.attempts,'error',c.last_error_code)) FILTER(WHERE c.status<>'COMPLETED'),'[]'::json))
    FROM (SELECT id,status,requested_to,universe_snapshot_id FROM historical_backfill_job WHERE job_type='DAILY' AND requested_to=?
          AND (NOT ? OR universe_snapshot_id=(SELECT id FROM universe_snapshot WHERE universe_code='NIFTY_500'
               ORDER BY observed_on DESC,received_at DESC LIMIT 1))
          ORDER BY created_at DESC LIMIT 1) j LEFT JOIN historical_backfill_chunk c ON c.job_id=j.id
    GROUP BY j.id,j.status,j.requested_to,j.universe_snapshot_id
    """;
  try(Connection db=DriverManager.getConnection(System.getenv("MARKETBRAIN_DB_URL"),System.getenv("MARKETBRAIN_DB_USERNAME"),System.getenv("MARKETBRAIN_DB_PASSWORD"))){
   db.setReadOnly(true);db.setAutoCommit(false);
   try(PreparedStatement st=db.prepareStatement(query)){
    st.setDate(1,Date.valueOf(args[0])); st.setBoolean(2,Boolean.parseBoolean(args[1])); st.setQueryTimeout(30);
    try(ResultSet r=st.executeQuery()){
     if(r.next()) System.out.println("MB_RESULT="+r.getString(1)); else System.out.println("MB_RESULT={\"status\":\"NO_DAILY_RUN\"}");
    }
   }
   db.rollback();
  }
 }
}
'@)
 $r.stage='compile'
 $null=javac.exe --release 21 -d $dir (Join-Path $dir 'ChunkCheck.java') 2>&1
 if($LASTEXITCODE -ne 0){throw 'COMPILE_FAILED'}
 $r.stage='copy'
 docker.exe exec $cid mkdir $remote | Out-Null
 if($LASTEXITCODE -ne 0){throw 'TEMP_CREATE_FAILED'}
 docker.exe cp (Join-Path $dir 'ChunkCheck.class') "${cid}:${remote}/ChunkCheck.class" | Out-Null
 if($LASTEXITCODE -ne 0){throw 'COPY_FAILED'}
 Write-Host "[50%] Reading persisted chunk results for $TradingDate."
 $r.stage='query'
 $lines=@(docker.exe exec $cid java "-Dloader.path=$remote/" '-Dloader.main=ChunkCheck' -cp /app/app.jar org.springframework.boot.loader.launch.PropertiesLauncher $TradingDate $CurrentUniverse.IsPresent.ToString() 2>&1)
 if($LASTEXITCODE -ne 0){throw 'QUERY_FAILED'}
 $records=@($lines | Where-Object { "$_".StartsWith('MB_RESULT=') })
 if($records.Count -ne 1){throw 'MISSING_QUERY_RESULT'}
 $r.run=([string]$records[0]).Substring(10) | ConvertFrom-Json
 $r.passed=$true
} catch{$r.failure=$_.FullyQualifiedErrorId}
finally{
 if($cid -and $remote -cmatch '^/tmp/mb-chunk-[a-f0-9]{32}$'){docker.exe exec $cid rm -f "$remote/ChunkCheck.class" 2>$null|Out-Null;docker.exe exec $cid rmdir $remote 2>$null|Out-Null}
 if(Test-Path -LiteralPath $dir){foreach($f in 'ChunkCheck.class','ChunkCheck.java'){Remove-Item -LiteralPath (Join-Path $dir $f) -ErrorAction SilentlyContinue};if(!(Get-ChildItem -LiteralPath $dir)){Remove-Item -LiteralPath $dir}}
 [IO.File]::WriteAllText($ResultPath,($r|ConvertTo-Json -Depth 7))
}
Write-Host "[100%] Daily chunk report: $ResultPath"
if(!$r.passed){throw 'Daily chunk query failed; see report.'}
$r.run|ConvertTo-Json -Depth 5
