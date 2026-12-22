package com.kynsoft.report.infrastructure.repository.command;

import com.kynsoft.report.infrastructure.entity.PosCobro;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Modifying;
import org.springframework.data.jpa.repository.Query;
import org.springframework.data.repository.query.Param;
import org.springframework.stereotype.Repository;

import java.util.UUID;

@Repository
public interface PosCobroWriteDataJPARepository extends JpaRepository<PosCobro, UUID> {

    /**
     * Atomic and race-free insert: a cobro already stored (another sale of the same
     * checkout, or a retry) is left untouched.
     *
     * @return 1 when inserted, 0 when it already existed
     */
    @Modifying
    @Query(value = "INSERT INTO pos_cobro (id, forma_pago, referencia, total, recibido, cambio, desglose, desglose_vuelto, created_at) "
            + "VALUES (:id, :formaPago, :referencia, :total, :recibido, :cambio, :desglose, :desgloseVuelto, now()) "
            + "ON CONFLICT (id) DO NOTHING", nativeQuery = true)
    int insertIfAbsent(@Param("id") UUID id,
                       @Param("formaPago") String formaPago,
                       @Param("referencia") String referencia,
                       @Param("total") Double total,
                       @Param("recibido") Double recibido,
                       @Param("cambio") Double cambio,
                       @Param("desglose") String desglose,
                       @Param("desgloseVuelto") String desgloseVuelto);
}
