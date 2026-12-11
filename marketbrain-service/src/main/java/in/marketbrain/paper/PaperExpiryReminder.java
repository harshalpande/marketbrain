package in.marketbrain.paper;

import com.fasterxml.jackson.databind.JsonNode;
import java.net.URI;
import java.net.http.HttpRequest;
import java.util.Arrays;
import java.util.List;
import java.util.Map;

/** Local supervised reminder for the previously delivered, expired paper fixture. */
public final class PaperExpiryReminder {
    static final String PROPOSAL = "PAYTM_TEST_d842f865078146839d9206da1a15f76d_EXPIRE";

    static Map<String,Object> message(JsonNode input, byte[] key) throws Exception {
        long chat = input.path("chat").asLong();
        if (chat <= 0 || !PROPOSAL.equals(input.path("proposal").asText()))
            throw new IllegalArgumentException("Expiry reminder identity mismatch");
        String plaintext = new PaperApprovalDelivery.Vault(key).open(input.path("sealed").asText(), PROPOSAL);
        String reject = PaperApprovalHttp.JSON.readTree(plaintext).path("reject").asText();
        if (!reject.matches("[A-Za-z0-9_-]{43}") || !PaperLedgerStore.hash(reject).equals(input.path("rejectHash").asText()))
            throw new IllegalArgumentException("Expiry reminder token mismatch");
        return Map.of("chat_id", chat, "protect_content", true,
                "text", "MarketBrain PAPER expiry test. Tap REJECT on this message now. The proposal has already expired. Expected result: EXPIRED. No order can be placed.",
                "reply_markup", Map.of("inline_keyboard", List.of(List.of(Map.of("text", "REJECT", "callback_data", "mbp:" + reject)))));
    }

    public static void main(String[] args) {
        String stage = "MODE";
        try (var transport = new PaperApprovalHttp.BoundedTransport()) {
            if (!"PAPER".equals(System.getenv("MARKETBRAIN_EXECUTION_MODE"))) throw new IllegalStateException();
            stage = "INPUT";
            byte[] data = System.in.readNBytes(8193);
            if (data.length > 8192) throw new IllegalArgumentException();
            var input = PaperApprovalHttp.JSON.readTree(data);
            stage = "KEY";
            var key = PaperApprovalStorage.readKey(System.getenv("MARKETBRAIN_PAPER_APPROVAL_KEY_FILE"));
            stage = "TOKEN";
            Map<String,Object> body;
            try { body = message(input, key); } finally { Arrays.fill(key, (byte) 0); }
            stage = "BOT";
            String bot = System.getenv("MARKETBRAIN_TELEGRAM_BOT_TOKEN");
            if (bot == null || !bot.matches("[0-9]{1,20}:[A-Za-z0-9_-]{10,200}")) throw new IllegalArgumentException();
            var request = HttpRequest.newBuilder(URI.create("https://api.telegram.org/bot" + bot + "/sendMessage"))
                    .timeout(PaperApprovalHttp.DEADLINE).header("Content-Type","application/json")
                    .POST(HttpRequest.BodyPublishers.ofByteArray(PaperApprovalHttp.JSON.writeValueAsBytes(body))).build();
            stage = "TRANSPORT";
            var response = transport.exchange(request);
            stage = response.status() >= 500 ? "HTTP_SERVER" : response.status() >= 400 ? "HTTP_CLIENT" : "RESPONSE";
            var reply = PaperApprovalHttp.parse(response);
            stage = "ACK";
            var result = reply.path("result");
            if (!reply.path("ok").asBoolean() || result.path("message_id").asLong() <= 0
                    || result.path("chat").path("id").asLong() != input.path("chat").asLong()
                    || !"private".equals(result.path("chat").path("type").asText())) throw new IllegalStateException();
            System.out.println("EXPIRY_REMINDER_SENT");
        } catch (Exception failure) {
            System.err.println("EXPIRY_REMINDER_" + stage);
            System.exit(1);
        }
    }
}
