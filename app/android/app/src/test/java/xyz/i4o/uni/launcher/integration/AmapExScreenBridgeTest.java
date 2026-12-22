package xyz.i4o.uni.launcher.integration;

import static org.junit.Assert.assertEquals;

import org.junit.Test;

public class AmapExScreenBridgeTest {
    @Test
    public void constantsMatchBytecodeVerifiedDcy11AmapContracts() {
        assertEquals("AUTONAVI_STANDARD_BROADCAST_RECV", AmapExScreenBridge.ACTION_RECV);
        assertEquals(30800, AmapExScreenBridge.PROTOCOL_EX_SCREEN_OPERA);
        assertEquals(30801, AmapExScreenBridge.PROTOCOL_EX_SCREEN_RENDER);
        assertEquals(1001, AmapExScreenBridge.WINDOW_LARGE_DCY11);
        assertEquals(1002, AmapExScreenBridge.WINDOW_WIDGET_DCY11);
        assertEquals(0, AmapExScreenBridge.OPERATE_OPEN);
        assertEquals(1, AmapExScreenBridge.OPERATE_CLOSE);
    }
}
