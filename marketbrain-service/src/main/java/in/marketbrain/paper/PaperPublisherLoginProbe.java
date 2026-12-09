package in.marketbrain.paper;

import java.sql.*;
import java.time.Instant;
import java.util.Map;
import java.util.Properties;

final class PaperPublisherLoginProbe {
    static final String HASH="0549C3EB132F089B85D95984B7883335814386EC4F7D5F9D0B896FC336401815";
    private static final String ROLE="marketbrain-paper-publisher";
    private static final String ALTER="ALTER ROLE \"marketbrain-paper-publisher\" ";
    private static final String ROLE_STATE=" FROM pg_catalog.pg_authid r WHERE rolname='marketbrain-paper-publisher'";
    static void require(boolean valid)throws SQLException {
        if(!valid)throw new SQLException("Publisher login probe condition failed");
    }
    static boolean flag(Connection c,String sql)throws SQLException {
        try(var s=c.createStatement();var r=s.executeQuery(sql)){return r.next()&&r.getBoolean(1);}
    }
    static void probe(PaperPublisherCredential.Request request,String password,Map<String,Object> report)throws Exception {
        require(password.matches("[a-f0-9]{64}"));
        var target=request.connection();
        Properties admin=PaperPublisherRehearsal.properties(target);
        Properties login=new Properties();login.putAll(admin);login.setProperty("user",ROLE);login.setProperty("password",password);
        login.setProperty("ApplicationName","marketbrain-publisher-login-test");
        String url=target.url();
        try(var c=DriverManager.getConnection(url,admin)){
            // Session lock covers the committed lease, the independent login and revocation.
            require(flag(c,"SELECT pg_try_advisory_lock(1987654321,15)"));
            PaperPublisherCredential.execute(c,target.target(),request.verifier(),true,report);
            report.put("status","AUTHENTICATION_PENDING");report.put("disabledStateVerified",false);
            c.setReadOnly(false);
            require(flag(c,"SELECT host(inet_client_addr())='127.0.0.1' AND (SELECT system_identifier::text FROM pg_control_system())='7679149914381758260' AND upper(encode(sha256(pg_read_binary_file(current_setting('hba_file'),0,1048577)),'hex'))='"+HASH+"' AND NOT EXISTS(SELECT FROM pg_hba_file_rules WHERE error IS NOT NULL)"));
            require(flag(c,"SELECT NOT rolcanlogin AND (rolvaliduntil IS NULL OR rolvaliduntil='infinity'::timestamptz)"+ROLE_STATE));
            requireDenied(url,login);
            String until;
            try(var s=c.createStatement();var r=s.executeQuery("SELECT extract(epoch FROM clock_timestamp())::bigint+90")){
                require(r.next());until=Instant.ofEpochSecond(r.getLong(1)).toString();
            }
            report.put("commitOutcome","UNKNOWN_AFTER_ATTEMPT");
            try {
                try(var s=c.createStatement()){s.execute(ALTER+"LOGIN VALID UNTIL '"+until+"'");}
                try(var publisher=DriverManager.getConnection(url,login)){
                    publisher.setReadOnly(true);publisher.setAutoCommit(false);
                    require(flag(publisher,"SELECT session_user=current_user AND current_user='marketbrain-paper-publisher' AND current_database()='marketbrain' AND host(inet_client_addr())='127.0.0.1' AND current_setting('transaction_read_only')='on'"));
                    publisher.rollback();
                }
            }finally{
                // A fresh administrator session can reconcile a lost commit acknowledgement.
                try(var cleanup=DriverManager.getConnection(url,admin);var s=cleanup.createStatement()){
                    try(var state=cleanup.prepareStatement("SELECT NOT rolcanlogin OR rolvaliduntil=?::timestamptz, rolpassword"+ROLE_STATE)){
                        state.setString(1,until);
                        try(var row=state.executeQuery()){
                            require(row.next() && row.getBoolean(1) && request.verifier().equals(row.getString(2)));
                        }
                    }
                    if(flag(cleanup,"SELECT rolcanlogin"+ROLE_STATE))s.execute(ALTER+"NOLOGIN VALID UNTIL 'infinity'");
                    require(flag(cleanup,"SELECT NOT rolcanlogin AND NOT EXISTS(SELECT FROM pg_stat_activity WHERE usesysid=r.oid)"+ROLE_STATE));
                    report.put("disabledStateVerified",true);report.put("loginEnabled",false);
                }
            }
            requireDenied(url,login);
            report.put("commitOutcome","LOGIN_REVOKED");report.put("status","PUBLISHER_CONNECTION_VERIFIED_LOGIN_DISABLED");
        }finally{admin.clear();login.clear();}
    }
    static void requireDenied(String url,Properties login)throws SQLException{
        try(var unexpected=DriverManager.getConnection(url,login)){
            throw new SQLException("Unexpected publisher authentication");
        }catch(SQLException e){if(!"28000".equals(e.getSQLState()))throw e;}
    }
}
