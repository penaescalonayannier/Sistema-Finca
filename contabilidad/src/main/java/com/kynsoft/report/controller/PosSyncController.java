package com.kynsoft.report.controller;

import com.kynsoft.report.applications.command.possync.PosSyncRequest;
import com.kynsoft.report.applications.command.possync.PosSyncResponse;
import com.kynsoft.report.applications.command.possync.SyncPosSalesCommand;
import com.kynsoft.report.applications.command.possync.SyncPosSalesMessage;
import com.kynsoft.share.core.infrastructure.bus.IMediator;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

/**
 * Receives offline sales from the Flutter POS app. Requires an authenticated user.
 */
@RestController
@RequestMapping("/api/pos")
public class PosSyncController {

    private final IMediator mediator;

    public PosSyncController(IMediator mediator) {
        this.mediator = mediator;
    }

    /** Synchronizes POS sales; the operation is idempotent per POS sale id. */
    @PostMapping("/sync")
    public ResponseEntity<PosSyncResponse> syncSales(@RequestBody PosSyncRequest request) {
        SyncPosSalesMessage message = mediator.send(new SyncPosSalesCommand(request));
        return ResponseEntity.ok(message.getResponse());
    }
}
