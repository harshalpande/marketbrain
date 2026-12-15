package in.marketbrain.telegram;

import static org.mockito.Mockito.*;
import static org.assertj.core.api.Assertions.*;
import java.util.Optional;
import java.time.Instant;
import org.junit.jupiter.api.Test;

class SingleSharePromptsTest {
    @Test void onlyOriginalOwnerAndTokenCanResolveOnce() {
        var client=mock(TelegramBotClient.class);
        var store=mock(TelegramStateStore.class);
        when(store.activeBinding()).thenReturn(Optional.of(new TelegramBinding(1,2,"owner")));
        var prompts=new SingleSharePrompts(client,store);
        var t=Instant.EPOCH;
        String token=(String)prompts.open("BUY","IDEA",100,t).get("token");
        prompts.click(new TelegramCallback("c",2,"private",3,"mb1:"+token+":Y"));
        assertThat(prompts.status(token,t)).isEqualTo("WAITING");
        prompts.click(new TelegramCallback("c",2,"private",1,"mb1:"+token+":N"));
        prompts.click(new TelegramCallback("d",2,"private",1,"mb1:"+token+":Y"));
        assertThat(prompts.status(token,t)).isEqualTo("REJECTED");
        String next=(String)prompts.open("BUY","IDEA",100,t).get("token");
        assertThat(prompts.status(next,t.plusSeconds(100))).isEqualTo("EXPIRED");
        prompts.click(new TelegramCallback("e",2,"private",1,"mb1:"+next+":Y"));
        assertThat(prompts.status(next,t.plusSeconds(100))).isEqualTo("EXPIRED");
    }
}
