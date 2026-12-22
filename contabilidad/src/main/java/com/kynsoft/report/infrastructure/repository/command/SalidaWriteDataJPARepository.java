package com.kynsoft.report.infrastructure.repository.command;

import com.kynsoft.report.infrastructure.entity.Salida;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Modifying;
import org.springframework.data.jpa.repository.Query;
import org.springframework.data.repository.query.Param;
import org.springframework.stereotype.Repository;

import java.util.Optional;
import java.util.UUID;

@Repository
public interface SalidaWriteDataJPARepository extends JpaRepository<Salida, UUID> {

    @Query("SELECT s.id FROM Salida s WHERE s.posId = :posId")
    Optional<UUID> findIdByPosId(@Param("posId") String posId);

    /**
     * Updates only the paid flag. Use it instead of save() for a Salida loaded through the read
     * datasource: saving that detached graph cascades its items and overwrites newer item state.
     */
    @Modifying(flushAutomatically = true)
    @Query("UPDATE Salida s SET s.pagado = :pagado WHERE s.id = :id")
    int updatePagado(@Param("id") UUID id, @Param("pagado") boolean pagado);
}
