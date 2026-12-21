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
  String query="SELECT i.id,i.symbol,i.isin,m.provider_instrument_key FROM universe_snapshot_member u JOIN instrument i ON i.id=u.instrument_id JOIN provider_instrument m ON m.instrument_id=i.id JOIN market_data_source s ON s.id=m.source_id WHERE u.snapshot_id=(SELECT id FROM universe_snapshot WHERE universe_code='NIFTY_500' ORDER BY observed_on DESC,received_at DESC LIMIT 1) AND u.source_symbol='JSWDULUX' AND u.match_status='MATCHED' AND s.code='UPSTOX' AND m.active AND i.active AND i.exchange='NSE' LIMIT 3";
  try(Connection db=DriverManager.getConnection(System.getenv("MARKETBRAIN_DB_URL"),System.getenv("MARKETBRAIN_DB_USERNAME"),System.getenv("MARKETBRAIN_DB_PASSWORD"))){
   db.setReadOnly(true);db.setAutoCommit(false);
   try(Statement st=db.createStatement()){
    st.setQueryTimeout(5);
    try(ResultSet r=st.executeQuery(query)){
     while(r.next()) System.out.println(r.getLong(1)+"|"+r.getString(2)+"|"+r.getString(3)+"|"+r.getString(4));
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
  if([string]$line -cmatch '^\d+\|[A-Z0-9-]+\|INE133A010(?:11|29)\|NSE_EQ\|INE133A010(?:11|29)){$r.rows+=[string]$line}
 }
 $r.passed=$r.rows.Count -gt 0
} catch{$r.failure=$_.FullyQualifiedErrorId}
finally{
 if($cid -and $remote -cmatch '^/tmp/mb-chunk-[a-f0-9]{32}$'){docker.exe exec $cid rm -f "$remote/ChunkCheck.class" 2>$null|Out-Null;docker.exe exec $cid rmdir $remote 2>$null|Out-Null}
 if(Test-Path -LiteralPath $dir){foreach($f in 'ChunkCheck.class','ChunkCheck.java'){Remove-Item -LiteralPath (Join-Path $dir $f) -ErrorAction SilentlyContinue};if(!(Get-ChildItem -LiteralPath $dir)){Remove-Item -LiteralPath $dir}}
 [IO.File]::WriteAllText($ResultPath,($r|ConvertTo-Json))
}
if(!$r.passed){exit 1}){$r.rows+=[string]$line}
 }
 $r.passed=$r.rows.Count -gt 0
} catch{$r.failure=$_.FullyQualifiedErrorId}
finally{
 if($cid -and $remote -cmatch '^/tmp/mb-chunk-[a-f0-9]{32}$'){docker.exe exec $cid rm -f "$remote/ChunkCheck.class" 2>$null|Out-Null;docker.exe exec $cid rmdir $remote 2>$null|Out-Null}
 if(Test-Path -LiteralPath $dir){foreach($f in 'ChunkCheck.class','ChunkCheck.java'){Remove-Item -LiteralPath (Join-Path $dir $f) -ErrorAction SilentlyContinue};if(!(Get-ChildItem -LiteralPath $dir)){Remove-Item -LiteralPath $dir}}
 [IO.File]::WriteAllText($ResultPath,($r|ConvertTo-Json))
}
if(!$r.passed){exit 1}