package in.marketbrain.news;

import com.fasterxml.jackson.databind.ObjectMapper;
import in.marketbrain.telegram.TelegramSystemNotificationGateway;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;

import java.io.IOException;
import java.net.URI;
import java.nio.file.*;
import java.time.*;
import java.time.format.DateTimeFormatter;

@Component
@ConditionalOnProperty(prefix="marketbrain.telegram", name="enabled", havingValue="true")
class NewsWatchDelivery {
    private final TelegramSystemNotificationGateway telegram;
    private final ObjectMapper mapper;
    private final Path inbox;
    private final String mode;

    NewsWatchDelivery(TelegramSystemNotificationGateway telegram, ObjectMapper mapper,
                      @Value("${marketbrain.review.output-directory:/marketbrain-review}") String directory,
                      @Value("${marketbrain.execution-mode}") String mode) {
        this.telegram = telegram;
        this.mapper = mapper;
        this.inbox = Path.of(directory).resolve("news-watch");
        this.mode = mode;
    }

    record Candidate(String id, String symbol, String isin, String event, long published,
                     long seen, long membershipChecked, String source) {}

    @Scheduled(fixedDelay=30000)
    void poll() throws IOException {
        if (!"PAPER".equals(mode) || !Files.isDirectory(inbox)) return;
        try (var files = Files.newDirectoryStream(inbox, "*.json")) {
            int processed = 0;
            for (var file : files) {
                if (++processed > 8) break;
                process(file, Instant.now().getEpochSecond());
            }
        }
    }

    void process(Path file, long now) throws IOException {
        String name = file.getFileName().toString();
        String id = name.substring(0, name.length()-5);
        Path claim = inbox.resolve(id + ".sending");
        // A retained claim needs operator review after an interrupted send.
        for (String extension : new String[]{".sending",".sent",".expired",".invalid",".unconfirmed"}) {
            if (Files.exists(inbox.resolve(id + extension))) {
                Files.deleteIfExists(file);
                return;
            }
        }
        try { Files.move(file, claim); }
        catch (NoSuchFileException | FileAlreadyExistsException ignored) { return; }
        String outcome = ".invalid";
        try {
            if (Files.isRegularFile(claim, LinkOption.NOFOLLOW_LINKS) && Files.size(claim) <= 8192) {
                Candidate c = mapper.readValue(claim.toFile(), Candidate.class);
                var published = Instant.ofEpochSecond(c.published()).atZone(ZoneId.of("Asia/Kolkata"));
                String expected = c.isin() + "-" + c.event() + "-" + published.toLocalDate().format(DateTimeFormatter.BASIC_ISO_DATE);
                URI url = URI.create(c.source());
                if (id.equals(expected) && id.equals(c.id()) && c.isin().matches("IN[A-Z0-9]{9}[0-9]")
                        && c.symbol().matches("[A-Z0-9][A-Z0-9&-]{0,29}") && c.event().matches("CONTRACT_AWARD|EARNINGS")
                        && "https".equalsIgnoreCase(url.getScheme()) && url.getHost()!=null && url.getHost().matches("(?i)[a-z0-9.-]+\\.[a-z]{2,}")
                        && url.getUserInfo()==null && (url.getPort()==-1 || url.getPort()==443)
                        && c.source().length()<=1500 && c.membershipChecked()>0 && c.membershipChecked()<=c.seen()
                        && c.published()<=c.seen() && c.seen()<=now) {
                    outcome = ".expired";
                    if (now-c.published()<=3600 && now-c.membershipChecked()<86400) {
                        String event = c.event().equals("EARNINGS") ? "earnings results" : "a contract award";
                        outcome = ".unconfirmed";
                        telegram.sendNote("news-watch-" + id, "PAPER WATCH | " + c.symbol()
                                + "\nA publisher reports " + event + ". Review the original story."
                                + "\nPublished " + published.format(DateTimeFormatter.ofPattern("dd MMM uuuu HH:mm", java.util.Locale.ENGLISH))
                                + " IST\n" + url);
                        outcome = ".sent";
                    }
                }
            }
        } catch (RuntimeException | IOException ignored) {
            // Keep the candidate and its outcome for inspection; avoid resending an uncertain delivery.
        }
        Files.move(claim, inbox.resolve(id + outcome));
    }
}
