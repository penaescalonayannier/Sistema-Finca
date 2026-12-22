package com.kynsoft.report.domain.services;

import com.kynsoft.report.domain.dto.PosCobroDto;

public interface IPosCobroService {

    /**
     * Stores the cobro unless one with the same id already exists (idempotent).
     *
     * @return true when it was inserted, false when it already existed
     */
    boolean registrar(PosCobroDto cobro);
}
