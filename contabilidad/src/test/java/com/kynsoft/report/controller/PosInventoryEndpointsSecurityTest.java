package com.kynsoft.report.controller;

import com.kynsoft.report.domain.services.IAlmacenFincaProductoService;
import com.kynsoft.report.domain.services.IAlmacenService;
import com.kynsoft.report.domain.services.IFincaProductoService;
import com.kynsoft.report.infrastructure.config.SecurityConfig;
import com.kynsoft.report.infrastructure.services.JwtService;
import com.kynsoft.report.infrastructure.services.TransferenciaAlmacenControlService;
import com.kynsoft.share.core.infrastructure.bus.IMediator;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.ValueSource;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.WebMvcTest;
import org.springframework.boot.test.mock.mockito.MockBean;
import org.springframework.context.annotation.Import;
import org.springframework.http.MediaType;
import org.springframework.security.core.userdetails.UserDetailsService;
import org.springframework.test.web.servlet.MockMvc;

import static org.mockito.Mockito.verifyNoInteractions;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

/**
 * The POS stock entry and product creation reuse these endpoints. They require an
 * authenticated session (401 without token, so the POS shows its re-login flow);
 * no role beyond authentication is required, as in the web.
 */
@WebMvcTest(controllers = {ProductoController.class, FincaProductoController.class, AlmacenController.class})
@Import(SecurityConfig.class)
@DisplayName("POS inventory endpoints security")
class PosInventoryEndpointsSecurityTest {

    @Autowired
    private MockMvc mockMvc;

    @MockBean
    private IMediator mediator;
    @MockBean
    private IAlmacenService almacenService;
    @MockBean
    private IAlmacenFincaProductoService almacenFincaProductoService;
    @MockBean
    private TransferenciaAlmacenControlService transferenciaControlService;
    @MockBean
    private IFincaProductoService fincaProductoService;
    @MockBean
    private JwtService jwtService;
    @MockBean
    private UserDetailsService userDetailsService;

    @ParameterizedTest
    @ValueSource(strings = {
            "/api/producto",
            "/api/finca-producto/asignar",
            "/api/almacen/7b0f6a0e-0000-4000-8000-000000000001/asignar-producto",
            "/api/almacen/7b0f6a0e-0000-4000-8000-000000000001/entrada"
    })
    @DisplayName("Rejects calls without token with 401 and does not execute them")
    void rejectsMissingTokenWith401(String path) throws Exception {
        mockMvc.perform(post(path).contentType(MediaType.APPLICATION_JSON).content("{}"))
                .andExpect(status().isUnauthorized());

        verifyNoInteractions(mediator, almacenFincaProductoService, fincaProductoService);
    }
}
