package com.oriolsoler.pua.repository;


import com.oriolsoler.pua.entities.Image;
import org.springframework.data.jpa.repository.Query;
import java.util.UUID;

import java.util.List;

public interface ImageRepository extends CrudRepository<Image, Integer> {
    interface Attachment {
        UUID getPuaId();
        UUID getId();
        String getType();
    }

    @Query("""
        select i.pua.id as puaId, i.id as id, i.type as type from Image i
        where year(i.pua.occurredAt) = :year and i.type is not null
        """)
    List<Attachment> findAttachments(int year);
}
