package com.kynsoft.report.infrastructure.services;

import com.kynsoft.report.domain.dto.PosCobroDto;
import com.kynsoft.report.domain.services.IPosCobroService;
import com.kynsoft.report.infrastructure.repository.command.PosCobroWriteDataJPARepository;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.util.Map;
import java.util.TreeMap;
import java.util.stream.Collectors;

@Service
public class PosCobroServiceImpl implements IPosCobroService {

    private final PosCobroWriteDataJPARepository repository;

    public PosCobroServiceImpl(PosCobroWriteDataJPARepository repository) {
        this.repository = repository;
    }

    @Override
    @Transactional
    public boolean registrar(PosCobroDto cobro) {
        return repository.insertIfAbsent(
                cobro.getId(),
                cobro.getFormaPago().name(),
                cobro.getReferencia(),
                cobro.getTotal(),
                cobro.getRecibido(),
                cobro.getCambio(),
                toJson(cobro.getDesglose()),
                toJson(cobro.getDesgloseVuelto())) > 0;
    }

    /** {"50":1,"100":2}, ordered by denomination; null when there is no breakdown. */
    static String toJson(Map<Integer, Integer> desglose) {
        if (desglose == null || desglose.isEmpty()) {
            return null;
        }
        return new TreeMap<>(desglose).entrySet().stream()
                .map(e -> "\"" + e.getKey() + "\":" + e.getValue())
                .collect(Collectors.joining(",", "{", "}"));
    }
}
