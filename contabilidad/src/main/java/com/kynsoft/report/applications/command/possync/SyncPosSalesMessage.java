package com.kynsoft.report.applications.command.possync;

import com.kynsoft.share.core.domain.bus.command.ICommandMessage;
import lombok.AllArgsConstructor;
import lombok.Getter;

@Getter
@AllArgsConstructor
public class SyncPosSalesMessage implements ICommandMessage {
    private PosSyncResponse response;
}
