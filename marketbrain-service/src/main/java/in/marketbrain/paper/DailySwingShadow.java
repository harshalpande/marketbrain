package in.marketbrain.paper;

import com.fasterxml.jackson.databind.ObjectMapper;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;
import java.io.IOException;
import java.math.BigDecimal;
import java.nio.channels.FileChannel;
import java.nio.file.*;
import java.time.*;
import java.util.*;

@Component
final class DailySwingShadow {
    record Item(String symbol, String isin, DailySwingPolicy.Row assessment, List<String> watchIds,
                VolumeSignal buySignal, VolumeSignal positionSignal, ClosedTrade closedTrade) {}
    record VolumeSignal(LocalDate signalDay, BigDecimal ratio, String group) {
        static VolumeSignal at(LocalDate day, BigDecimal ratio) {
            if (ratio == null || ratio.signum() < 0) return new VolumeSignal(day, null, "UNKNOWN");
            return new VolumeSignal(day, ratio, ratio.compareTo(BigDecimal.ONE) > 0 ? "ABOVE_AVERAGE" : "AT_OR_BELOW_AVERAGE");
        }
    }
    record ClosedTrade(VolumeSignal entrySignal, String exitReason) {}

    static Item observedItem(String symbol, String isin, DailySwingPolicy.Row row, List<String> watches,
                             LocalDate day, BigDecimal ratio, Item old) {
        var signal = "BUY".equals(row.decision()) ? VolumeSignal.at(day, ratio) : null;
        VolumeSignal held = null;
        if (row.position() != null && old != null) {
            held = "PAPER_BUY".equals(row.openingEvent()) ? old.buySignal() : old.positionSignal();
        }
        var closed = "PAPER_SELL".equals(row.openingEvent())
                ? new ClosedTrade(old.positionSignal(), old.assessment().reason()) : null;
        return new Item(symbol, isin, row, watches, signal, held, closed);
    }
    // Capture the evidence actually visible at assessment; corroboration is a separate step.
    static Map<String,List<String>> observedWatches(Path inbox, LocalDate day, Instant now) throws IOException {
        Map<String,List<String>> result=new HashMap<>();
        if(Files.notExists(inbox))return result;
        String suffix=day.format(java.time.format.DateTimeFormatter.BASIC_ISO_DATE);
        try(var files=Files.newDirectoryStream(inbox,"*-"+suffix+".*")){
            for(Path path:files){
                String file=path.getFileName().toString();
                if(!file.matches("IN[A-Z0-9]{9}[0-9]-(EARNINGS|CONTRACT_AWARD)-"+suffix+"\\.(json|sent|sending|unconfirmed)"))continue;
                if(!Files.isRegularFile(path, LinkOption.NOFOLLOW_LINKS))continue;
                com.fasterxml.jackson.databind.JsonNode n;
                try{
                    if(Files.size(path)>8192)continue;
                    n=WATCH_MAPPER.readTree(path.toFile());
                }catch(NoSuchFileException | java.io.FileNotFoundException moved){continue;}
                String id=file.substring(0,file.lastIndexOf('.'));
                long published=n.path("published").asLong(-1), seen=n.path("seen").asLong(-1);
                if(n==null || !id.equals(n.path("id").asText()) || published<=0 || seen<published ||
                        seen>now.getEpochSecond() || published<now.getEpochSecond()-3600)continue;
                String isin=id.substring(0,12);
                if(isin.equals(n.path("isin").asText()))result.computeIfAbsent(isin,k->new ArrayList<>()).add(id);
            }
        }
        result.values().forEach(Collections::sort);
        return result;
    }
    private static final ObjectMapper WATCH_MAPPER=new ObjectMapper();
    record Report(String version, LocalDate day, Instant observedAt, String snapshot, String priorSnapshot,
                  BigDecimal budget, BigDecimal targetPct, DailySwingPolicy.Costs costs,
                  Map<Long,Item> items, boolean ordersEnabled) {}
    private static final ZoneId IST=ZoneId.of("Asia/Kolkata");
    private static final String VERSION="DAILY_SMA20_SHADOW_V1";
    private final JdbcTemplate jdbc;
    private final ObjectMapper json;
    private final Path directory;
    private final String mode;
    private final BigDecimal budget,target;
    private final DailySwingPolicy.Costs costs;
    private final DailySwingPolicy policy;
    DailySwingShadow(JdbcTemplate jdbc,ObjectMapper json,
            @Value("${marketbrain.review.output-directory:/marketbrain-review}") String review,
            @Value("${marketbrain.execution-mode:PAPER}") String mode,
            @Value("${marketbrain.swing.budget:10000}") BigDecimal budget,
            @Value("${marketbrain.swing.target-percent:3}") BigDecimal target,
            @Value("${marketbrain.swing.buy-fixed:25}") BigDecimal buyFixed,
            @Value("${marketbrain.swing.sell-fixed:45}") BigDecimal sellFixed,
            @Value("${marketbrain.swing.buy-bps:25}") BigDecimal buyBps,
            @Value("${marketbrain.swing.sell-bps:25}") BigDecimal sellBps,
            @Value("${marketbrain.swing.operating-per-round-trip:10}") BigDecimal operating) {
        this.jdbc=jdbc; this.json=json; this.directory=Path.of(review,"daily-swing-shadow");
        this.mode=mode; this.budget=budget; this.target=target;
        costs=new DailySwingPolicy.Costs(buyFixed,sellFixed,buyBps,sellBps,operating);
        policy=new DailySwingPolicy(budget,target,costs);
    }

    @Scheduled(fixedDelay=300000)
    void poll() throws IOException {
        poll(ZonedDateTime.now(IST));
    }

    void poll(ZonedDateTime now) throws IOException {
        if(!"PAPER".equals(mode) || now.getHour()<16)return;
        var day=now.toLocalDate();
        Files.createDirectories(directory);
        Path dest=directory.resolve(day+".json");
        if(Files.exists(dest))return;
        try(var channel=FileChannel.open(directory.resolve("capture.lock"),StandardOpenOption.CREATE,StandardOpenOption.WRITE);
            var lock=channel.tryLock()){
            if(lock==null || Files.exists(dest))return;
            var runs=jdbc.query("""
                    SELECT a.target_date, CASE WHEN a.status='COMPLETED' AND r.status='COMPLETED'
                        AND r.requested_as_of=a.target_date AND r.feature_set_version='TECHNICAL_V1'
                        AND u.universe_code='NIFTY_500' THEN r.id END AS id
                    FROM daily_feature_snapshot_automation a
                    LEFT JOIN feature_snapshot_run r ON r.id=a.feature_snapshot_run_id
                    LEFT JOIN universe_snapshot u ON u.id=r.universe_snapshot_id
                    WHERE a.target_date<=? ORDER BY a.target_date DESC LIMIT 2
                    """,(rs,i)->new Run(rs.getObject(1,LocalDate.class),rs.getObject(2,UUID.class)),day);
            if(runs.isEmpty() || !runs.getFirst().day.equals(day) || runs.getFirst().id==null)return;
            var previous=runs.size()>1?runs.get(1):new Run(null,null);
            Report last=previousReport(day);
            boolean contiguous=last!=null && previous.id!=null && last.day.equals(previous.day)
                    && last.snapshot.equals(previous.id.toString());
            var watches=observedWatches(directory.resolveSibling("news-watch"),day,now.toInstant());
            var items=new TreeMap<Long,Item>();
            jdbc.query("""
                    SELECT a.instrument_id,a.symbol,i.isin,
                     CASE WHEN a.classification='ELIGIBLE' AND a.effective_as_of=? THEN a.latest_open END op,
                     CASE WHEN a.classification='ELIGIBLE' AND a.effective_as_of=? THEN a.latest_close END cl,
                     a.sma20,b.latest_close,b.sma20,
                     b.classification='ELIGIBLE' AND b.effective_as_of=? AND b.latest_close=a.previous_close
                       AND NOT EXISTS (SELECT 1 FROM market_candle m WHERE m.instrument_id=a.instrument_id
                       AND m.interval_code='days:1' AND m.is_complete AND m.opened_at>=?
                       AND m.opened_at<?) AS continuous, a.volume_ratio20
                    FROM feature_snapshot_item a JOIN instrument i ON i.id=a.instrument_id
                    LEFT JOIN feature_snapshot_item b ON b.run_id=? AND b.instrument_id=a.instrument_id
                    WHERE a.run_id=? ORDER BY a.instrument_id
                    """, rs->{
                long id=rs.getLong(1); boolean linked=rs.getBoolean(9);
                var old=last==null?null:last.items.get(id);
                var bar=new DailySwingPolicy.Bar(rs.getBigDecimal(4),rs.getBigDecimal(5),rs.getBigDecimal(6),
                        linked?rs.getBigDecimal(7):null,linked?rs.getBigDecimal(8):null);
                var assessment=policy.assess(day,bar,old==null?null:old.assessment,contiguous && linked);
                items.put(id,observedItem(rs.getString(2),rs.getString(3),assessment,watches.getOrDefault(rs.getString(3),List.of()),
                        day,rs.getBigDecimal("volume_ratio20"),old));
            },day,day,previous.day,(previous.day==null?day:previous.day.plusDays(1)).atStartOfDay(IST).toOffsetDateTime(),
                day.atStartOfDay(IST).toOffsetDateTime(),previous.id,runs.getFirst().id);
            if(items.size()!=500)throw new IllegalStateException("Incomplete swing universe");
            // Keep open sleeves visible even when an issuer leaves the daily universe.
            if(last!=null)last.items.forEach((id,item)->{
                if(item.assessment.position()!=null && !items.containsKey(id))
                    items.put(id,observedItem(item.symbol,item.isin,policy.assess(day,
                            new DailySwingPolicy.Bar(null,null,null,null,null),item.assessment,false),List.of(),day,null,item));
            });
            var report=new Report(VERSION,day,now.toInstant(),runs.getFirst().id.toString(),Objects.toString(previous.id,null),
                    budget,target,costs,items,false);
            var tmp=Files.createTempFile(directory,"assessment-",".tmp");
            try{json.writeValue(tmp.toFile(),report);Files.move(tmp,dest,StandardCopyOption.ATOMIC_MOVE);}
            finally{Files.deleteIfExists(tmp);}
        }
    }
    private record Run(LocalDate day,UUID id){}
    private Report previousReport(LocalDate day)throws IOException{
        try(var files=Files.list(directory)){
            var latest=files.filter(p->p.getFileName().toString().matches("[0-9]{4}-[0-9]{2}-[0-9]{2}\\.json"))
                    .filter(p->p.getFileName().toString().compareTo(day+".json")<0).max(Comparator.naturalOrder());
            if(latest.isEmpty())return null;
            var old=json.readValue(latest.get().toFile(),Report.class);
            if(!VERSION.equals(old.version)||old.ordersEnabled || budget.compareTo(old.budget)!=0 ||
                    target.compareTo(old.targetPct)!=0 || !costs.equals(old.costs))
                throw new IllegalStateException("Swing cohort policy changed; preserve the original cohort");
            return old;
        }
    }
}
