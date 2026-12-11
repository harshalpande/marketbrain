package in.marketbrain.paper;

import org.junit.jupiter.api.Test;
import static org.junit.jupiter.api.Assertions.*;

class PaperExpiryReminderTest {
    @Test void onlyOriginalRejectTokenCanAppearOnFreshMessage() throws Exception {
        var json = PaperApprovalHttp.JSON;
        byte[] key = new byte[32];
        String accept = "a".repeat(43), reject = "b".repeat(43);
        var vault = new PaperApprovalDelivery.Vault(key);
        var input = json.createObjectNode().put("chat", 22).put("proposal", PaperExpiryReminder.PROPOSAL)
                .put("sealed", vault.seal(json.writeValueAsString(new PaperApprovalReview.Tokens(accept, reject)), PaperExpiryReminder.PROPOSAL))
                .put("rejectHash", PaperLedgerStore.hash(reject));
        var message = json.valueToTree(PaperExpiryReminder.message(input, key));
        var buttons = message.at("/reply_markup/inline_keyboard/0");
        assertEquals(1, buttons.size());
        assertEquals("mbp:" + reject, buttons.get(0).path("callback_data").asText());
        assertFalse(message.toString().contains(accept));
        input.put("rejectHash", PaperLedgerStore.hash(accept));
        assertThrows(IllegalArgumentException.class, () -> PaperExpiryReminder.message(input, key));
    }
}
