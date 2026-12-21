#requires -Version 7.5
param([string]$ResultPath,[ValidateSet('Observe')][string]$Mode)
$ErrorActionPreference='Stop'
$id=[guid]::NewGuid().ToString('N')
$dir=Join-Path $env:TEMP "mb-chunk-$id"
$remote="/tmp/mb-chunk-$id"
$r=@{passed=$false;ordersEnabled=$false;rows=@();stage='identity'}
try{
 $container=@(docker.exe ps -q --filter 'label=com.docker.compose.service=marketbrain-service')
 if($LASTEXITCODE -ne 0 -or $container.Count -ne 1 -or $container[0] -cnotmatch '^[a-f0-9]{12}$'){throw 'CONTAINER_IDENTITY'}
 $cid=$container[0]
 $null=New-Item -ItemType Directory $dir
 [IO.File]::WriteAllText((Join-Path $dir 'ChunkCheck.java'),@'
import java.sql.*;
public class ChunkCheck {
 public static void main(String[] args) throws Exception {
  String query="SELECT j.requested_to,c.from_date,c.to_date,c.status,c.attempts,c.last_error_code,c.provider_instrument_key FROM historical_backfill_job j JOIN historical_backfill_chunk c ON c.job_id=j.id WHERE j.job_type='DAILY' AND j.requested_to BETWEEN DATE '2026-12-14' AND DATE '2026-12-21' AND c.source_symbol='JSWDULUX' ORDER BY j.requested_to,c.id LIMIT 16";
  try(Connection db=DriverManager.getConnection(System.getenv("MARKETBRAIN_DB_URL"),System.getenv("MARKETBRAIN_DB_USERNAME"),System.getenv("MARKETBRAIN_DB_PASSWORD"))){
   db.setReadOnly(true);db.setAutoCommit(false);
   try(Statement st=db.createStatement()){
    st.setQueryTimeout(5);
    try(ResultSet r=st.executeQuery(query)){
     while(r.next()) System.out.println(r.getDate(1)+"|"+r.getDate(2)+"|"+r.getDate(3)+"|"+r.getString(4)+"|"+r.getInt(5)+"|"+r.getString(6)+"|"+r.getString(7));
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
 $r.stage='query'
 $lines=@(docker.exe exec $cid java "-Dloader.path=$remote/" '-Dloader.main=ChunkCheck' -cp /app/app.jar org.springframework.boot.loader.launch.PropertiesLauncher 2>&1)
 if($LASTEXITCODE -ne 0){throw 'QUERY_FAILED'}
 foreach($line in $lines){
  if([string]$line -cmatch '^\d{4}-\d\d-\d\d\|\d{4}-\d\d-\d\d\|\d{4}-\d\d-\d\d\|[A-Z_]+\|[0-3]\|(?:null|[A-Z0-9_]{1,64})\|NSE_EQ\|[A-Z0-9]{12}$'){$r.rows+=[string]$line}
 }
 $r.passed=$r.rows.Count -gt 0
} catch{$r.failure=$_.FullyQualifiedErrorId}
finally{
 if($cid -and $remote -cmatch '^/tmp/mb-chunk-[a-f0-9]{32}$'){docker.exe exec $cid rm -f "$remote/ChunkCheck.class" 2>$null|Out-Null;docker.exe exec $cid rmdir $remote 2>$null|Out-Null}
 if(Test-Path -LiteralPath $dir){foreach($f in 'ChunkCheck.class','ChunkCheck.java'){Remove-Item -LiteralPath (Join-Path $dir $f) -ErrorAction SilentlyContinue};if(!(Get-ChildItem -LiteralPath $dir)){Remove-Item -LiteralPath $dir}}
 [IO.File]::WriteAllText($ResultPath,($r|ConvertTo-Json))
}
if(!$r.passed){exit 1}