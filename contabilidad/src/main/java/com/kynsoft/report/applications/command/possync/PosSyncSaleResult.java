package com.kynsoft.report.applications.command.possync;

import lombok.AllArgsConstructor;
import lombok.Getter;
import lombok.NoArgsConstructor;
import lombok.Setter;

/**
 * Result for a single sale sync attempt.
 */
@Getter
@Setter
@NoArgsConstructor
@AllArgsConstructor
public class PosSyncSaleResult {
    /** Original POS sale ID */
    private String posId;

    /** Created Salida ID in backend (if successful) */
    private String salidaId;

    /** Status: synced, failed */
    private String status;

    /** Error message (if failed) */
    private String error;
}
