package in.marketbrain.paper;

import static in.marketbrain.paper.PaperAccountEngineering.*;
import static in.marketbrain.paper.PaperLedgerStore.*;
import static in.marketbrain.paper.PaperLedgerVerification.*;
import static in.marketbrain.paper.PaperLedgerVerification.eq;

/** Disposable database only. Prices and fees are synthetic test inputs. */
public final class PaperSingleShareProbe {
    public static void main(String[] args) throws Exception {
        if (args.length != 2 || !args[1].matches("paper_verify_[a-f0-9]{32}"))
            throw new IllegalArgumentException("Fixture schema required");
        String schema = args[1];
        boolean buy = switch (args[0]) {
            case "--prepare" -> true;
            case "--recover" -> false;
            default -> throw new IllegalArgumentException("Invalid fixture phase");
        };
        if (buy) initialize(schema, null);
        var store = store(schema);
        if (!buy) {
            eq(number(schema,"SELECT cash FROM paper_ledger_account"), INITIAL_CASH_PAISE - 1183);
            eq(number(schema,"SELECT quantity FROM paper_ledger_position"), 1L);
            eq(store.execute(1, fillCommand(true)).revision(), 2L);
        }
        long price = buy ? 1181 : 1185;
        var terms = terms(buy, price);
        var approved = store.execute(1, new Command("approve-" + terms.orderId(), buy ? 0 : 2, T,
                Kind.APPROVE,1,terms,null,quote(price),permit(terms),null));
        eq(approved.reservedCashPaise(), buy ? 1183L : 0L);
        var fill = fillCommand(buy);
        var receipt = store.execute(1, fill);
        eq(store.execute(1, fill), receipt);
        eq(receipt.cashPaise(), buy ? INITIAL_CASH_PAISE - 1183 : INITIAL_CASH_PAISE);
        eq(receipt.reservedCashPaise(), 0L);
        eq(number(schema,"SELECT coalesce(sum(quantity),0) FROM paper_ledger_position"), buy ? 1L : 0L);
        eq(number(schema,"SELECT count(*) FROM paper_ledger_fill"), buy ? 1L : 2L);
        eq(number(schema,"SELECT revision FROM paper_ledger_account"), buy ? 2L : 4L);
        System.out.println(buy ? "BUY_PERSISTED" : "RESTART_AND_SELL_RECONCILED");
    }
    private static Approval terms(boolean buy, long price) {
        String id = buy ? "buy" : "sell";
        return new Approval("approval-" + id,id,"FIXTURE",buy ? Side.BUY : Side.SELL,1,price,price,price,2,T,T.plusSeconds(100));
    }
    private static Command fillCommand(boolean buy) {
        long price = buy ? 1181 : 1185;
        var terms = terms(buy, price);
        return new Command("fill-" + terms.orderId(),buy ? 1 : 3,T,Kind.FILL,0,null,
                new Fill("f-" + terms.orderId(), terms.orderId(),1,price,2),quote(price),permit(terms),null);
    }
}
