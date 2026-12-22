package com.kynsoft.report.applications.command.possync;

import lombok.AllArgsConstructor;
import lombok.Getter;
import lombok.NoArgsConstructor;
import lombok.Setter;

import java.util.List;

/**
 * Response from POS sync operation.
 */
@Getter
@Setter
@NoArgsConstructor
@AllArgsConstructor
public class PosSyncResponse {
    /** Results for each sale */
    private List<PosSyncSaleResult> results;

    /** Number of successfully synced sales */
    private int synced;

    /** Number of failed sales */
    private int failed;

    /** Summary message */
    private String message;
}
