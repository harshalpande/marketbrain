package in.marketbrain.paper;

import java.sql.Connection;
import java.sql.DriverManager;
import java.sql.SQLException;
import java.util.Properties;
import org.junit.jupiter.api.Test;
import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.Mockito.*;

class PaperPublisherLoginProbeTest {
    @Test void acceptsDisabledRoleDenialAndPropagatesOtherFailures() throws Exception {
        var login=new Properties();
        try(var driver=mockStatic(DriverManager.class)){
            var wrongPassword=new SQLException("fixture","28P01");
            var outage=new SQLException("fixture","08001");
            var disabled=new SQLException("fixture","28000");
            driver.when(()->DriverManager.getConnection("fixture",login))
                .thenThrow(disabled,wrongPassword,outage);
            PaperPublisherLoginProbe.requireDenied("fixture",login);
            assertSame(wrongPassword,assertThrows(SQLException.class,()->PaperPublisherLoginProbe.requireDenied("fixture",login)));
            assertSame(outage,assertThrows(SQLException.class,()->PaperPublisherLoginProbe.requireDenied("fixture",login)));
        }
    }
    @Test void closesUnexpectedSessionAndFails() throws Exception {
        var login=new Properties();
        var connection=mock(Connection.class);
        try(var driver=mockStatic(DriverManager.class)){
            driver.when(()->DriverManager.getConnection("fixture",login)).thenReturn(connection);
            assertThrows(SQLException.class,()->PaperPublisherLoginProbe.requireDenied("fixture",login));
            verify(connection).close();
        }
    }
}
