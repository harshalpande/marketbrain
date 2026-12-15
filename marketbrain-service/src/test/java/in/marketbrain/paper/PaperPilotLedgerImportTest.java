package in.marketbrain.paper;

import static org.junit.jupiter.api.Assertions.*;
import com.fasterxml.jackson.databind.node.*;
import java.sql.*;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable;

class PaperPilotLedgerImportTest {
    static ObjectNode fixture(){
        var report=PaperPilotLedgerImport.JSON.createObjectNode();
        report.put("runId",PaperPilotLedgerImport.RUN).put("status","SINGLE_SHARE_TELEGRAM_PAPER_RECONCILED").put("ordersEnabled",false);
        var rows=report.putArray("pilotReceipts");
        long base=1797325000000L;
        int i=0;
        for(String phase:new String[]{"BUY_PENDING","BOUGHT","SELL_PENDING","RECONCILED"}){
            var row=rows.addObject();
            row.put("run",PaperPilotLedgerImport.RUN).put("phase",phase).put("referencePaise",1151)
                .put("deadlineMs",base+100000+(i>=2?10000:0)).put("observedEpochMilliseconds",base+5000*i)
                .put("tradeEpochMilliseconds",base+5000*i-1000).put("buyPaise",1151).put("sellPaise",1152)
                .put("holding",0).put("feesPaise",4).put("cashChangePaise",-3);
            row.putObject("identity").put("symbol","IDEA").put("isin","INE669E01016").put("instrumentId",862).put("securityId",14366);
            i++;
        }
        return report;
    }
    @Test void translatesAcceptedLegsAndRejectsStaleFill(){
        var f=fixture();
        assertEquals(4,PaperPilotLedgerImport.commands(f).size());
        ((ObjectNode)f.get("pilotReceipts").get(3)).put("tradeEpochMilliseconds",1L);
        assertThrows(IllegalStateException.class,()->PaperPilotLedgerImport.commands(f));
    }

    @Test @EnabledIfEnvironmentVariable(named="MB_PILOT_FIXTURE_JDBC",matches="jdbc:postgresql://127\\.0\\.0\\.1:[0-9]+/postgres")
    void postgresPreviewRollbackApplyReplayAndNewConnectionVerification()throws Exception{
        String url=System.getenv("MB_PILOT_FIXTURE_JDBC");
        String password=System.getenv("MB_PILOT_FIXTURE_PASSWORD");
        String schema="pilot_fixture_"+java.util.UUID.randomUUID().toString().replace("-","");
        var commands=PaperPilotLedgerImport.commands(fixture());
        try(var c=DriverManager.getConnection(url,"postgres",password);var s=c.createStatement()){
            s.execute("CREATE SCHEMA "+schema);c.setSchema(schema);
            c.setAutoCommit(false);
            s.execute(PaperLedgerVerification.resource("/db/migration/V1__create_marketbrain_paper_foundation.sql"));
            s.execute("INSERT INTO instrument(id,exchange,symbol,isin,display_name) VALUES(862,'NSE','IDEA','INE669E01016','Fixture')");
            s.execute(PaperLedgerVerification.resource("/db/migration/V27__attach_paper_application_ledger.sql"));
            c.commit();
            assertEquals("PAPER_IMPORT_PREVIEW_VERIFIED",PaperPilotLedgerImport.process(c,commands,"preview"));
            try(var r=s.executeQuery("SELECT revision FROM paper_ledger_account")){assertTrue(r.next());assertEquals(0,r.getLong(1));}
            c.commit();
            assertEquals("PAPER_IMPORT_BOOKED",PaperPilotLedgerImport.process(c,commands,"apply"));
            assertEquals("PAPER_IMPORT_ALREADY_BOOKED",PaperPilotLedgerImport.process(c,commands,"apply"));
        }
        try(var c=DriverManager.getConnection(url,"postgres",password)){
            c.setSchema(schema);
            assertEquals("PAPER_IMPORT_PERSISTENCE_VERIFIED",PaperPilotLedgerImport.process(c,commands,"verify"));
        }
    }
}
