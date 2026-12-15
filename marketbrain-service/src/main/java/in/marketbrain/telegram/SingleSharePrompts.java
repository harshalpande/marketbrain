package in.marketbrain.telegram;

import java.math.BigDecimal;
import java.time.Instant;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.stereotype.Component;

/** A single supervised rehearsal prompt. Decisions alone have no ledger or broker authority. */
@Component
@ConditionalOnProperty(name="marketbrain.telegram.enabled", havingValue="true")
public final class SingleSharePrompts {
    private final TelegramBotClient client;
    private final TelegramStateStore state;
    private String token, side, decision;
    private Instant deadline;
    private long openedNanos;
    private long owner, chat;

    SingleSharePrompts(TelegramBotClient client, TelegramStateStore state) {
        this.client = client;
        this.state = state;
    }

    public synchronized Map<String,Object> open(String side, String symbol, long paise, Instant now) {
        if (!List.of("BUY","SELL").contains(side) || !symbol.matches("[A-Z0-9][A-Z0-9&-]{0,29}")
                || paise < 1 || paise > 500000) throw new IllegalArgumentException("Invalid pilot terms");
        if ("WAITING".equals(decision) && now.isBefore(deadline)) throw new IllegalStateException("Prompt active");
        var binding = state.activeBinding().orElseThrow();
        token = UUID.randomUUID().toString().replace("-","");
        owner = binding.userId();
        chat = binding.chatId();
        this.side = side;
        deadline = now.plusSeconds(100);
        openedNanos = System.nanoTime();
        decision = "WAITING";
        var buttons = List.of(Map.of("text","Paper " + side,"callback_data","mb1:" + token + ":Y"),
                Map.of("text","Reject","callback_data","mb1:" + token + ":N"));
        String message = "PAPER rehearsal | " + side + " 1 " + symbol + " | reference INR "
                + BigDecimal.valueOf(paise,2) + " | 0.5% maximum slippage | expires " + deadline;
        try {
            client.sendMessage(chat,message,Map.of("inline_keyboard",List.of(buttons)));
        } catch (RuntimeException failure) {
            decision = "DELIVERY_UNCONFIRMED";
            throw failure;
        }
        return Map.of("token",token,"deadlineMs",deadline.toEpochMilli());
    }

    public synchronized String status(String id, Instant now) {
        if (token == null || !token.equals(id)) return "UNKNOWN";
        if ("WAITING".equals(decision) && !now.isBefore(deadline)) decision = "EXPIRED";
        return decision;
    }

    synchronized String click(TelegramCallback callback) {
        String[] parts = callback.data().split(":",-1);
        if (parts.length != 3 || !parts[1].equals(token) || owner != callback.userId() || chat != callback.chatId()
                || !List.of("Y","N").contains(parts[2]) || !"WAITING".equals(decision)) return "Paper prompt closed.";
        if (System.nanoTime()-openedNanos >= 100_000_000_000L) {
            decision = "EXPIRED";
            return "Paper prompt expired.";
        }
        decision = parts[2].equals("Y") ? "ACCEPTED" : "REJECTED";
        return side + " decision received for paper validation.";
    }
}
