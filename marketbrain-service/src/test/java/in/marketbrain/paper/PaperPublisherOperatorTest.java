package in.marketbrain.paper;

import java.util.List;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.ValueSource;
import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.Mockito.*;

class PaperPublisherOperatorTest {
    final String id = "a".repeat(32);
    final PaperPublisherRuntime runtime = mock(PaperPublisherRuntime.class);
    final PaperPaytmReviewPublisher publisher = mock(PaperPaytmReviewPublisher.class);
    final PaperPaytmReviewPublisher.Plan plan = mock(PaperPaytmReviewPublisher.Plan.class);

    @ParameterizedTest @ValueSource(strings={"UNLOCK","LOCK","PUBLISH","PUBLISH -1","PUBLISH arbitrary-stock","CHECK extra"})
    void rejectsUnexpectedCommands(String input) {
        assertEquals("REFUSED",new PaperPublisherOperator(runtime,()->true).apply(input));
        verifyNoInteractions(runtime);
    }
    @Test void bothCredentialsRequiredAndCheckOnlyObserves() throws Exception {
        when(runtime.ready()).thenReturn(false,true,true);
        assertEquals("LOCKED",new PaperPublisherOperator(runtime,()->true).apply("PUBLISH "+id));
        assertEquals("LOCKED",new PaperPublisherOperator(runtime,()->false).apply("PUBLISH "+id));
        assertEquals("UNLOCKED",new PaperPublisherOperator(runtime,()->true).apply("CHECK"));
        verify(runtime,never()).open();
    }
    PaperPublisherOperator ready() throws Exception {
        when(runtime.ready()).thenReturn(true);
        when(runtime.open()).thenReturn(publisher);
        when(publisher.prepare(id,1L,"RELIANCE")).thenReturn(plan);
        when(publisher.enqueue(plan)).thenReturn(List.of("PENDING","PENDING","PENDING"));
        return new PaperPublisherOperator(runtime,()->true);
    }
    @Test void sendsOnlyAfterAtomicEnqueueInCaseOrder() throws Exception {
        var operator=ready();
        when(publisher.dispatch(eq(plan),anyString())).thenReturn("SENT");
        assertEquals("THREE_SENT", operator.apply("PUBLISH "+id));
        var order=inOrder(publisher);
        order.verify(publisher).prepare(id,1L,"RELIANCE");
        order.verify(publisher).enqueue(plan);
        for(String scenario:List.of("ACCEPT","REJECT","EXPIRE"))order.verify(publisher).dispatch(plan,scenario);
        order.verifyNoMoreInteractions();
    }
    @Test void stopsOnUncertainSend() throws Exception {
        var operator=ready();
        when(publisher.dispatch(plan,"ACCEPT")).thenReturn("UNCERTAIN");
        assertEquals("PUBLISH_DISPATCH_ACCEPT",operator.apply("PUBLISH "+id));
        verify(publisher,times(1)).dispatch(eq(plan),anyString());
    }
    @Test void existingDeliveryPreventsWholeBatchReplay() throws Exception {
        var operator=ready();
        when(publisher.enqueue(plan)).thenReturn(List.of("SENT","PENDING","PENDING"));
        assertEquals("PUBLISH_ENQUEUE",operator.apply("PUBLISH "+id));
        verify(publisher,never()).dispatch(any(),anyString());
    }
    @ParameterizedTest @ValueSource(strings={"OPEN","PREPARE","ENQUEUE"})
    void identifiesStageBeforeDispatch(String stage) throws Exception {
        var operator=ready();
        var failure=new IllegalStateException("private detail");
        switch(stage){
            case "OPEN" -> when(runtime.open()).thenThrow(failure);
            case "PREPARE" -> when(publisher.prepare(id,1L,"RELIANCE")).thenThrow(failure);
            case "ENQUEUE" -> when(publisher.enqueue(plan)).thenThrow(failure);
        }
        assertEquals("PUBLISH_"+stage,operator.apply("PUBLISH "+id));
        verify(publisher,never()).dispatch(any(),anyString());
    }
    @Test void clientRoutesOnlyExactOperatorRequests() {
        assertEquals(PaperRuntimeControl.OPERATOR_SOCKET,PaperRuntimeControl.controlSocket(new String[]{"PUBLISH",id,"--operator"}));
        assertEquals(PaperRuntimeControl.OPERATOR_SOCKET,PaperRuntimeControl.controlSocket(new String[]{"CHECK","--operator"}));
        assertThrows(IllegalArgumentException.class,()->PaperRuntimeControl.controlSocket(new String[]{"PUBLISH",id,"--publisher"}));
    }
}
