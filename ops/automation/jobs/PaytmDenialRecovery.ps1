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
import java.net.*;
import java.net.http.*;
import java.time.Duration;
import java.util.regex.*;
public class ChunkCheck {
 public static void main(String[] args) throws Exception {
  var client=HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(8)).build();
  for(String key:new String[]{"INE133A01011","INE133A01029"}){
   for(boolean intraday:new boolean[]{false,true}){
    String path=(intraday?"intraday/":"")+"NSE_EQ%7C"+key+"/days/1"+(intraday?"":"/2026-12-20/2026-10-16");
    var request=HttpRequest.newBuilder(URI.create("https://api.upstox.com/v3/historical-candle/"+path))
        .timeout(Duration.ofSeconds(15)).header("Accept","application/json")
        .header("Authorization","Bearer "+System.getenv("MARKETBRAIN_UPSTOX_ANALYTICS_TOKEN")).GET().build();
    var response=client.send(request,HttpResponse.BodyHandlers.ofString());
    var code=Pattern.compile("UDAPI[0-9]+").matcher(response.body());
    var days=Pattern.compile("\"(2026-[0-9]{2}-[0-9]{2})T").matcher(response.body());
    int n=0;while(days.find())n++;
    System.out.println(key+"|"+(intraday?"INTRADAY":"HISTORICAL")+"|"+response.statusCode()+"|"+(code.find()?code.group():"NONE")+"|"+n);
   }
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
  if([string]$line -cmatch '^INE133A010(?:11|29)\|(?:INTRADAY|HISTORICAL)\|\d{3}\|(?:NONE|UDAPI\d+)\|\d+){$r.rows+=[string]$line}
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