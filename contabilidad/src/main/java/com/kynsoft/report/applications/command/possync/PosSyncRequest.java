package com.kynsoft.report.applications.command.possync;

import lombok.AllArgsConstructor;
import lombok.Getter;
import lombok.NoArgsConstructor;
import lombok.Setter;

import java.util.List;

/**
 * Request containing all sales to sync from POS app.
 */
@Getter
@Setter
@NoArgsConstructor
@AllArgsConstructor
public class PosSyncRequest {
    private List<PosSyncSale> sales;
}
