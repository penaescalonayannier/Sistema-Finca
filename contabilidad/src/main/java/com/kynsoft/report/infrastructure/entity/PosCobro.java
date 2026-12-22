package com.kynsoft.report.infrastructure.entity;

import jakarta.persistence.Column;
import jakarta.persistence.Entity;
import jakarta.persistence.Id;
import jakarta.persistence.Table;
import lombok.Getter;
import lombok.NoArgsConstructor;
import lombok.Setter;

import java.time.LocalDateTime;
import java.util.UUID;

/** Payment of a POS checkout; written only through an insert-if-absent query. */
@Getter
@Setter
@NoArgsConstructor
@Entity
@Table(name = "pos_cobro")
public class PosCobro {

    @Id
    @Column(name = "id")
    private UUID id;

    @Column(name = "forma_pago", nullable = false, length = 20)
    private String formaPago;

    @Column(name = "referencia", length = 100)
    private String referencia;

    @Column(name = "total", nullable = false)
    private Double total;

    @Column(name = "recibido")
    private Double recibido;

    @Column(name = "cambio")
    private Double cambio;

    /** JSON object: denomination -> count. */
    @Column(name = "desglose", columnDefinition = "TEXT")
    private String desglose;

    /** JSON object: denomination -> count of the bills handed back as change. */
    @Column(name = "desglose_vuelto", columnDefinition = "TEXT")
    private String desgloseVuelto;

    @Column(name = "created_at", nullable = false)
    private LocalDateTime createdAt;
}
