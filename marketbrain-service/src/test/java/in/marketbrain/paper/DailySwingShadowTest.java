package in.marketbrain.paper;

import java.nio.file.*;
import java.time.*;
import java.math.BigDecimal;
import java.util.*;
import com.fasterxml.jackson.databind.ObjectMapper;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;
import static org.junit.jupiter.api.Assertions.*;

class DailySwingShadowTest {
    @TempDir Path root;
    @Test void completedSnapshotProducesOneImmutableDailyReport() throws Exception {
        var db=new org.springframework.jdbc.core.JdbcTemplate(new org.springframework.jdbc.datasource.DriverManagerDataSource(
                "jdbc:h2:mem:"+UUID.randomUUID()+";MODE=PostgreSQL;DB_CLOSE_DELAY=-1"));
        db.execute("create table daily_feature_snapshot_automation(target_date date,status varchar,feature_snapshot_run_id uuid)");
        db.execute("create table feature_snapshot_run(id uuid,status varchar,requested_as_of date,feature_set_version varchar,universe_snapshot_id uuid)");
        db.execute("create table universe_snapshot(id uuid,universe_code varchar)");
        db.execute("create table instrument(id bigint,symbol varchar,isin varchar)");
        db.execute("create table market_candle(instrument_id bigint,interval_code varchar,is_complete boolean,opened_at timestamp with time zone)");
        db.execute("create table feature_snapshot_item(run_id uuid,instrument_id bigint,symbol varchar,classification varchar,effective_as_of date,latest_open numeric,latest_close numeric,sma20 numeric,previous_close numeric,volume_ratio20 numeric(20,6))");
        var universe=UUID.randomUUID();
        db.update("insert into universe_snapshot values(?,'NIFTY_500')",universe);
        db.execute("insert into instrument select x,'T'||x,'ISIN'||x from system_range(1,500)");
        var mapper=new ObjectMapper().findAndRegisterModules();
        var worker=new DailySwingShadow(db,mapper,root.toString(),"PAPER",new BigDecimal("10000"),new BigDecimal("3"),
                BigDecimal.ONE,BigDecimal.ONE,BigDecimal.ONE,BigDecimal.ONE,BigDecimal.TEN);
        var first=LocalDate.parse("2026-12-15");
        var zone=ZoneId.of("Asia/Kolkata");
        for(int i=0;i<5;i++){
            var day=first.plusDays(i);
            var run=UUID.randomUUID();
            db.update("insert into daily_feature_snapshot_automation values(?,'COMPLETED',?)",day,run);
            db.update("insert into feature_snapshot_run values(?,'COMPLETED',?,'TECHNICAL_V1',?)",run,day,universe);
            db.update("insert into feature_snapshot_item select ?,id,symbol,'ELIGIBLE',?,100,?,100,?,case when id=1 then ? else 1 end from instrument",
                    run,day,new int[]{99,101,103,98,99}[i],new int[]{97,99,101,103,98}[i],i==1?2:1);
            worker.poll(day.atTime(17,0).atZone(zone));
            Path file=root.resolve("daily-swing-shadow/"+day+".json");
            String bytes=Files.readString(file);
            var report=mapper.readValue(bytes,DailySwingShadow.Report.class);
            assertEquals(500,report.items().size());
            var row=report.items().get(1L).assessment();
            if(i==0)assertEquals("EXCLUDED",row.decision());
            if(i==1){
                assertEquals("BUY",row.decision());
                assertEquals("ABOVE_AVERAGE",report.items().get(1L).buySignal().group());
                assertEquals("AT_OR_BELOW_AVERAGE",report.items().get(2L).buySignal().group());
            }
            if(i==2)assertEquals("PAPER_BUY",row.openingEvent());
            if(i==4){
                assertEquals("PAPER_SELL",row.openingEvent());
                var closed=report.items().get(1L).closedTrade();
                assertEquals("ADVERSE_CROSS",closed.exitReason());
                assertEquals(first.plusDays(1),closed.entrySignal().signalDay());
                assertEquals("ABOVE_AVERAGE",closed.entrySignal().group());
                assertNull(report.items().get(1L).positionSignal());
            }
            worker.poll(day.atTime(18,0).atZone(zone));
            assertEquals(bytes,Files.readString(file));
        }
    }
    @Test void legacyPositionKeepsUnknownEntryVolumeOnExit() throws Exception {
        var mapper=new ObjectMapper().findAndRegisterModules();
        var day=LocalDate.parse("2026-12-17");
        var legacy=mapper.readValue("""
                {"symbol":"TEST","isin":"TEST","watchIds":[],"assessment":{"decision":"SELL",
                 "reason":"TIME_EXIT","position":{"shares":1,"entered":"2026-11-16","debit":100}}}
                """,DailySwingShadow.Item.class);
        var result=new DailySwingPolicy.Row(null,"BUY","UP_CROSS","PAPER_SELL",BigDecimal.TEN,
                BigDecimal.TEN,null,BigDecimal.ONE,BigDecimal.ONE);
        var item=DailySwingShadow.observedItem("TEST","TEST",result,List.of(),day,BigDecimal.TEN,legacy);
        assertNull(item.closedTrade().entrySignal());
        assertEquals("TIME_EXIT",item.closedTrade().exitReason());
        assertEquals("ABOVE_AVERAGE",item.buySignal().group());
        assertEquals("UNKNOWN",DailySwingShadow.VolumeSignal.at(day,null).group());
    }

    @Test void captureMatchesOnlyVisibleFreshItemsAndRoundTripsState() throws Exception {
        var day=LocalDate.parse("2026-12-16");
        var now=Instant.parse("2026-12-16T11:00:00Z");
        String isin="INE002A01018", id=isin+"-EARNINGS-20261216";
        var mapper=new ObjectMapper().findAndRegisterModules();
        var data=new HashMap<String,Object>(Map.of("id",id,"isin",isin,"published",now.getEpochSecond()-30,"seen",now.getEpochSecond()));
        Path file=root.resolve(id+".sent");
        mapper.writeValue(file.toFile(),data);
        assertEquals(List.of(id),DailySwingShadow.observedWatches(root,day,now).get(isin));
        assertTrue(DailySwingShadow.observedWatches(root,day,now.plusSeconds(3600)).isEmpty());
        assertTrue(DailySwingShadow.observedWatches(root,day,now.minusSeconds(1)).isEmpty());
        var costs=new DailySwingPolicy.Costs(BigDecimal.ONE,BigDecimal.ONE,BigDecimal.ONE,BigDecimal.ONE,BigDecimal.TEN);
        var pos=new DailySwingPolicy.Position(10,day,BigDecimal.valueOf(1500));
        var row=new DailySwingPolicy.Row(pos,"HOLD","NO_CROSS","NONE",BigDecimal.TEN,BigDecimal.TEN,null,null,null);
        var report=new DailySwingShadow.Report("v",day,now,"today","prior",BigDecimal.valueOf(3000),BigDecimal.TEN,costs,
                Map.of(3L,new DailySwingShadow.Item("RELIANCE",isin,row,List.of(id),null,null,null)),false);
        assertEquals(report,mapper.readValue(mapper.writeValueAsBytes(report),DailySwingShadow.Report.class));
    }
}
