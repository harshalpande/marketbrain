package in.marketbrain.news;

import com.fasterxml.jackson.databind.ObjectMapper;
import in.marketbrain.telegram.TelegramSystemNotificationGateway;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;
import java.nio.file.*;
import java.time.Instant;
import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.Mockito.*;

class NewsWatchDeliveryTest {
    @TempDir Path root;
    @Test void deliveryExpiryDuplicateAndUncertainSend() throws Exception {
        Path inbox = Files.createDirectory(root.resolve("news-watch"));
        var telegram = mock(TelegramSystemNotificationGateway.class);
        var mapper = new ObjectMapper();
        var worker = new NewsWatchDelivery(telegram,mapper,root.toString(),"PAPER");
        long now = Instant.parse("2026-12-15T21:00:00Z").getEpochSecond();
        String id = "INE002A01018-EARNINGS-20261216";
        var article = new NewsWatchDelivery.Candidate(id,"RELIANCE","INE002A01018","EARNINGS",now,now,now,"https://publisher.example/story");
        Path file = inbox.resolve(id+".json");
        mapper.writeValue(file.toFile(),article);
        worker.process(file,now);
        assertTrue(Files.exists(inbox.resolve(id+".sent")));
        mapper.writeValue(file.toFile(),article);
        worker.process(file,now);
        verify(telegram,times(1)).sendNote(eq("news-watch-"+id),contains(article.source()));
        Files.delete(inbox.resolve(id+".sent"));
        mapper.writeValue(file.toFile(),article);
        worker.process(file,now+3601);
        assertTrue(Files.exists(inbox.resolve(id+".expired")));
        Files.delete(inbox.resolve(id+".expired"));
        doThrow(new IllegalStateException()).when(telegram).sendNote(anyString(),anyString());
        mapper.writeValue(file.toFile(),article);
        worker.process(file,now);
        assertTrue(Files.exists(inbox.resolve(id+".unconfirmed")));
    }
}
