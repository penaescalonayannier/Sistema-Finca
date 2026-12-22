package com.kynsoft.report.applications.command.possync;

import com.kynsoft.share.core.domain.bus.command.ITypedCommand;
import lombok.Getter;

/**
 * Synchronizes a batch of offline POS sales, creating one Salida per sale.
 * Each sale is processed independently; the response reports the outcome per sale.
 */
@Getter
public class SyncPosSalesCommand implements ITypedCommand<SyncPosSalesMessage> {

    private final PosSyncRequest request;
    private SyncPosSalesMessage message;

    public SyncPosSalesCommand(PosSyncRequest request) {
        this.request = request;
    }

    void setResponse(PosSyncResponse response) {
        this.message = new SyncPosSalesMessage(response);
    }

    @Override
    public SyncPosSalesMessage getMessage() {
        return message;
    }
}
