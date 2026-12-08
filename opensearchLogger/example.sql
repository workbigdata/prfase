BEGIN
    -- Обычный лог
    pkg_opensearch_logger.log_info('Запуск ночного расчета отчетов');

    -- Лог ошибки в блоке EXCEPTION
EXCEPTION
    WHEN OTHERS THEN
        pkg_opensearch_logger.log_error(
            p_message    => SQLERRM,
            p_extra_json => dbms_utility.format_error_backtrace
        );
        RAISE;
END;


DECLARE
    l_client_clob CLOB;
BEGIN
    dbms_lob.createtemporary(l_client_clob, TRUE);
    FOR i IN 1 .. apex_application.g_f01.count LOOP
        dbms_lob.writeappend(l_client_clob, length(apex_application.g_f01(i)), apex_application.g_f01(i));
    END LOOP;

    pkg_opensearch_logger.log_event(
        p_level      => 'ERROR',
        p_message    => 'Frontend JS Error',
        p_source     => 'APEX_JS',
        p_extra_json => l_client_clob
    );

    dbms_lob.freetemporary(l_client_clob);
END;
