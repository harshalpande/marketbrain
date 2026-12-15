package in.marketbrain.paper;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import java.security.MessageDigest;
import java.sql.*;
import java.time.Instant;
import java.util.*;
import static in.marketbrain.paper.PaperAccountEngineering.*;
import static in.marketbrain.paper.PaperLedgerStore.*;

/** Local operator CLI for the verified, historical paper rehearsal. No HTTP entry point. */
public final class PaperPilotLedgerImport {
    static final String RUN="06a1833fd44e447284d25916310c0af2";
    static final String DIGEST="CEAF01BB676D301272D0C38B8138E2EA6B41B427843739ABE779CB9350DAB402";
    static final long OPENING=10_000_000L, ENDING=OPENING-3;
    static final Policy POLICY=PaperReviewTestPolicy.paytmPolicy().limits();
    static final ObjectMapper JSON=new ObjectMapper();

    public static void main(String[] args) {
        try {
            check(args.length==1 && List.of("preview","apply","verify").contains(args[0]),"MODE");
            check("PAPER".equals(System.getenv("MARKETBRAIN_EXECUTION_MODE")),"PAPER_MODE");
            byte[] encoded=System.in.readNBytes(32769);
            check(encoded.length<=32768,"REPORT_SIZE");
            byte[] bytes=Base64.getDecoder().decode(new String(encoded,java.nio.charset.StandardCharsets.US_ASCII).trim());
            check(HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256").digest(bytes)).equalsIgnoreCase(DIGEST),"REPORT_DIGEST");
            List<Command> commands=commands(JSON.readTree(bytes));
            try(Connection c=DriverManager.getConnection(System.getenv("MARKETBRAIN_DB_URL"),
                    System.getenv("MARKETBRAIN_DB_USERNAME"),System.getenv("MARKETBRAIN_DB_PASSWORD"))) {
                System.out.println(process(c,commands,args[0]));
            }
        } catch(Exception failure) {
            String code=failure instanceof SQLException sql ? "SQL_"+sql.getSQLState() : failure.getMessage();
            System.err.println("PAPER_IMPORT_"+(code!=null && code.matches("[A-Z0-9_]{1,64}")?code:"VALIDATION_FAILED"));
            System.exit(1);
        }
    }

    static List<Command> commands(JsonNode report) {
        check(RUN.equals(report.path("runId").asText()) && "SINGLE_SHARE_TELEGRAM_PAPER_RECONCILED".equals(report.path("status").asText())
                && report.path("ordersEnabled").isBoolean() && !report.get("ordersEnabled").booleanValue(),"RESULT");
        JsonNode rows=report.path("pilotReceipts");
        String[] phases={"BUY_PENDING","BOUGHT","SELL_PENDING","RECONCILED"};
        check(rows.isArray() && rows.size()==4,"PHASES");
        for(int i=0;i<4;i++){
            JsonNode r=rows.get(i), identity=r.path("identity");
            check(phases[i].equals(r.path("phase").asText()) && RUN.equals(r.path("run").asText())
                    && "IDEA".equals(identity.path("symbol").asText()) && "INE669E01016".equals(identity.path("isin").asText())
                    && num(identity,"instrumentId")==862 && num(identity,"securityId")==14366,"RECEIPT_IDENTITY");
        }
        check(num(rows.get(3),"cashChangePaise")==-3 && num(rows.get(3),"feesPaise")==4 && num(rows.get(3),"holding")==0,"RECONCILIATION");
        List<Command> result=new ArrayList<>(4);
        addLeg(result,Side.BUY,rows.get(0),rows.get(1),1151);
        addLeg(result,Side.SELL,rows.get(2),rows.get(3),1152);
        return List.copyOf(result);
    }

    private static void addLeg(List<Command> out, Side side, JsonNode pending, JsonNode filled,long expectedPrice) {
        String id="paper-"+RUN+"-"+side.name();
        long reference=num(pending,"referencePaise"), expiry=num(pending,"deadlineMs");
        long observed=num(filled,"observedEpochMilliseconds"), trade=num(filled,"tradeEpochMilliseconds");
        long price=num(filled,side==Side.BUY?"buyPaise":"sellPaise");
        check(price==expectedPrice && reference>0 && reference<=500000 && observed>=expiry-100000 && observed<expiry
                && trade<=observed && observed-trade<=15000,"PRICE_OR_TIME");
        Approval approval=new Approval(id+"-approval",id,"IDEA",side,1,reference,
                (reference*995+999)/1000,Math.min(500000,reference*1005/1000),2,
                Instant.ofEpochMilli(expiry-100000),Instant.ofEpochMilli(expiry));
        // Historical bookkeeping uses the recorded post-acceptance price observation for both entries.
        Instant at=Instant.ofEpochMilli(observed);
        Quote quote=new Quote("IDEA",price,at);
        RiskPermit permit=new RiskPermit(approval.approvalId(),id,at,true);
        out.add(new Command(id+"-approve",out.size(),at,Kind.APPROVE,862,approval,null,quote,permit,null));
        out.add(new Command(id+"-fill",out.size(),at,Kind.FILL,0,null,new Fill(id+"-1",id,1,price,2),quote,permit,null));
    }

    static String process(Connection c,List<Command> commands,String mode) throws SQLException {
        boolean verify="verify".equals(mode);
        check(verify || "apply".equals(mode) || "preview".equals(mode),"MODE");
        c.setReadOnly(verify);
        c.setTransactionIsolation(verify?Connection.TRANSACTION_REPEATABLE_READ:Connection.TRANSACTION_READ_COMMITTED);
        c.setAutoCommit(false);
        try {
            PaperLedgerStore.configure(c);
            scalar(c,"SELECT count(*) FROM instrument WHERE id=862 AND active AND exchange='NSE' AND symbol='IDEA' AND isin='INE669E01016'",1);
            // Match the normal writer lock order. A competing import waits, then sees the committed result.
            String lock=verify?"":" FOR UPDATE";
            try(var s=statement(c,"SELECT id FROM paper_portfolio WHERE id=1 AND active AND execution_mode='PAPER'"+lock);var r=s.executeQuery()){
                check(r.next(),"ACCOUNT");
            }
            long revision;
            try(var s=statement(c,"SELECT revision,opening_cash FROM paper_ledger_account WHERE portfolio_id=1"+lock);var r=s.executeQuery()){
                check(r.next() && r.getLong(2)==OPENING,"OPENING");revision=r.getLong(1);
            }
            if(revision==0 && !verify){
                scalar(c,"SELECT count(*) FROM paper_ledger_position WHERE portfolio_id=1",0);
                var store=new PaperLedgerStore(()->{throw new SQLException("Unexpected connection");},POLICY);
                for(Command cmd:commands) store.executeInTransaction(c,1,cmd);
            } else check(revision==4,"ACCOUNT_REVISION");
            verifyBooked(c,commands);
            if("preview".equals(mode)) {c.rollback();return "PAPER_IMPORT_PREVIEW_VERIFIED";}
            c.commit();
            return verify?"PAPER_IMPORT_PERSISTENCE_VERIFIED":revision==4?"PAPER_IMPORT_ALREADY_BOOKED":"PAPER_IMPORT_BOOKED";
        } catch(SQLException|RuntimeException failure){c.rollback();throw failure;}
    }

    private static void verifyBooked(Connection c,List<Command> commands) throws SQLException {
        scalar(c,"SELECT count(*) FROM paper_portfolio WHERE id=1 AND current_cash=99999.97",1);
        scalar(c,"SELECT count(*) FROM paper_ledger_account WHERE portfolio_id=1 AND cash=9999997 AND reserved=0 AND revision=4",1);
        scalar(c,"SELECT count(*) FROM paper_ledger_position WHERE portfolio_id=1 AND instrument_id=862 AND quantity=0 AND reserved=0",1);
        scalar(c,"SELECT count(*) FROM paper_ledger_fill WHERE portfolio_id=1",2);
        for(Command cmd:commands){
            try(var s=statement(c,"SELECT payload FROM paper_ledger_command WHERE portfolio_id=1 AND revision=? AND command_id=?",
                    cmd.expectedRevision()+1,cmd.id());var r=s.executeQuery()){
                check(r.next() && PaperPersistenceEngineering.encode(cmd).equals(r.getString(1)),"COMMAND_HISTORY");
            }
            if(cmd.fill()!=null){
                try(var s=statement(c,"SELECT payload FROM paper_ledger_fill WHERE portfolio_id=1 AND fill_id=? AND order_id=?",
                        cmd.fill().fillId(),cmd.fill().orderId());var r=s.executeQuery()){
                    check(r.next() && PaperPersistenceEngineering.encode(cmd.fill()).equals(r.getString(1)),"FILL_HISTORY");
                }
            }
        }
    }
    private static void scalar(Connection c,String sql,long required)throws SQLException {
        try(var s=statement(c,sql);var r=s.executeQuery()){check(r.next() && r.getLong(1)==required,"PROJECTION");}
    }
    private static long num(JsonNode node,String name){
        JsonNode value=node.path(name);check(value.isIntegralNumber() && value.canConvertToLong(),"NUMBER");return value.longValue();
    }
    private static void check(boolean ok,String message){if(!ok)throw new IllegalStateException(message);}
}
