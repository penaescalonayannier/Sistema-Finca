package com.kynsoft.report.controller;

import com.kynsoft.report.applications.command.possync.PosSyncResponse;
import com.kynsoft.report.applications.command.possync.SyncPosSalesCommand;
import com.kynsoft.report.applications.command.possync.SyncPosSalesMessage;
import com.kynsoft.report.infrastructure.services.JwtService;
import com.kynsoft.report.infrastructure.config.SecurityConfig;
import com.kynsoft.share.core.infrastructure.bus.IMediator;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.WebMvcTest;
import org.springframework.boot.test.mock.mockito.MockBean;
import org.springframework.context.annotation.Import;
import org.springframework.http.MediaType;
import org.springframework.security.core.userdetails.User;
import org.springframework.security.core.userdetails.UserDetailsService;
import org.springframework.test.web.servlet.MockMvc;

import java.util.List;

import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

/**
 * The POS app relies on HTTP 401 to detect an expired session and keep its
 * offline sales untouched, so unauthenticated calls must not answer 403.
 */
@WebMvcTest(PosSyncController.class)
@Import(SecurityConfig.class)
@DisplayName("PosSyncController security")
class PosSyncControllerSecurityTest {

    private static final String BODY = "{\"sales\":[]}";

    @Autowired
    private MockMvc mockMvc;

    @MockBean
    private IMediator mediator;

    @MockBean
    private JwtService jwtService;

    @MockBean
    private UserDetailsService userDetailsService;

    @Test
    @DisplayName("Rejects a request without token with 401")
    void rejectsMissingTokenWith401() throws Exception {
        mockMvc.perform(post("/api/pos/sync").contentType(MediaType.APPLICATION_JSON).content(BODY))
                .andExpect(status().isUnauthorized());

        verify(mediator, never()).send(any(SyncPosSalesCommand.class));
    }

    @Test
    @DisplayName("Rejects an expired token with 401")
    void rejectsExpiredTokenWith401() throws Exception {
        when(jwtService.extractUsername("expired")).thenThrow(new IllegalStateException("JWT expired"));

        mockMvc.perform(post("/api/pos/sync")
                        .header("Authorization", "Bearer expired")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(BODY))
                .andExpect(status().isUnauthorized());

        verify(mediator, never()).send(any(SyncPosSalesCommand.class));
    }

    @Test
    @DisplayName("Accepts a valid token and delegates to the command")
    void acceptsValidToken() throws Exception {
        var user = User.withUsername("pos").password("x").roles("TRABAJADOR").build();
        when(jwtService.extractUsername("valid")).thenReturn("pos");
        when(userDetailsService.loadUserByUsername("pos")).thenReturn(user);
        when(jwtService.isTokenValid(eq("valid"), any())).thenReturn(true);
        when(jwtService.extractRol(anyString())).thenReturn(null);
        when(mediator.send(any(SyncPosSalesCommand.class)))
                .thenReturn(new SyncPosSalesMessage(new PosSyncResponse(List.of(), 0, 0, "No sales to sync")));

        mockMvc.perform(post("/api/pos/sync")
                        .header("Authorization", "Bearer valid")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(BODY))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.message").value("No sales to sync"));
    }
}
