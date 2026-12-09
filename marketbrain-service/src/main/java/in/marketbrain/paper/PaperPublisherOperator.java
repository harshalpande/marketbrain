package in.marketbrain.paper;

import java.util.List;
import java.util.function.BooleanSupplier;

/** Single pilot instrument and attached paper portfolio. Access is through the private operator socket. */
final class PaperPublisherOperator {
    private final PaperPublisherRuntime runtime;
    private final BooleanSupplier writerUnlocked;

    PaperPublisherOperator(PaperPublisherRuntime runtime, BooleanSupplier writerUnlocked) {
        this.runtime = runtime;
        this.writerUnlocked = writerUnlocked;
    }

    String apply(String command) {
        if (!command.equals("CHECK") && !command.matches("PUBLISH [a-f0-9]{32}")) return "REFUSED";
        if (!runtime.ready() || !writerUnlocked.getAsBoolean()) return "LOCKED";
        if (command.equals("CHECK")) return "UNLOCKED";
        try {
            var publisher = runtime.open();
            var plan = publisher.prepare(command.substring(8), 1L, "RELIANCE");
            if (!writerUnlocked.getAsBoolean() || !runtime.ready()) return "LOCKED";
            if (!publisher.enqueue(plan).equals(List.of("PENDING", "PENDING", "PENDING"))) return "REVIEW_REQUIRED";
            for (String scenario : List.of("ACCEPT", "REJECT", "EXPIRE")) {
                if (!writerUnlocked.getAsBoolean() || !runtime.ready()) return "REVIEW_REQUIRED";
                if (!"SENT".equals(publisher.dispatch(plan, scenario))) return "REVIEW_REQUIRED";
            }
            return "THREE_SENT";
        } catch (Exception failure) {
            // A lost acknowledgement can follow a durable enqueue or send. Never retry here.
            return "REVIEW_REQUIRED";
        }
    }
}
