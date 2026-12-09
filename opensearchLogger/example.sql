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




1. Базовое логирование (INFO, WARN, ERROR)

Используется в любых процедурах и функциях для фиксации шагов бизнес-логики:
BEGIN
    -- Простой информационный лог
    pkg_opensearch_logger.log_info('Пользователь запустил формирование отчета');

    -- Предупреждение с дополнительными данными в JSON
    pkg_opensearch_logger.log_warn(
        p_message    => 'Время ответа внешнего API превысило 3 секунды',
        p_extra_json => '{"endpoint": "/api/v1/rates", "duration_ms": 3420}'
    );

    -- Ошибка с указанием кастомного источника (p_source)
    pkg_opensearch_logger.log_event(
        p_level      => 'ERROR',
        p_message    => 'Не найден договор контрагента',
        p_source     => 'BILLING_MODULE',
        p_extra_json => '{"client_id": 45012, "contract_num": "DOG-99"}'
    );
END;
/


2. Перехват исключений (EXCEPTION) со стеком вызовов

Идеально для блоков EXCEPTION, чтобы в OpenSearch улетали текст ошибки (SQLERRM), номер строки (format_error_backtrace) и цепочка вызовов (format_call_stack):

CREATE OR REPLACE PROCEDURE process_payment (p_payment_id IN NUMBER) IS
    l_error_json CLOB;
BEGIN
    -- Бизнес-логика обработки платежа...
    IF p_payment_id IS NULL THEN
        raise_application_error(-20001, 'ID платежа не может быть пустым');
    END IF;

    pkg_opensearch_logger.log_info(
        p_message    => 'Платеж успешно проведен',
        p_extra_json => '{"payment_id": ' || p_payment_id || '}'
    );

EXCEPTION
    WHEN OTHERS THEN
        -- Формируем чистый JSON с деталями ошибки
        apex_json.initialize_clob_output;
        apex_json.open_object;
        apex_json.write('payment_id', p_payment_id);
        apex_json.write('sqlcode',    SQLCODE);
        apex_json.write('sqlerrm',    SQLERRM);
        apex_json.write('backtrace',  dbms_utility.format_error_backtrace);
        apex_json.write('call_stack', dbms_utility.format_call_stack);
        apex_json.close_object;
        l_error_json := apex_json.get_clob_output;
        apex_json.free_clob_output;

        pkg_opensearch_logger.log_event(
            p_level      => 'ERROR',
            p_message    => 'Ошибка проведения платежа: ' || SQLERRM,
            p_source     => 'PAYMENT_SERVICE',
            p_extra_json => l_error_json
        );

        RAISE; -- Пробрасываем ошибку дальше, если нужно остановить транзакцию
END;
/



3. Внутри процессов и валидаций Oracle APEX 22.2

Когда вы вызываете пакет внутри Page Process или Dynamic Action (Execute Server-side Code), пакет автоматически подтянет :APP_ID, :APP_PAGE_ID, :APP_USER и :APP_SESSION:

DECLARE
    l_details CLOB;
BEGIN
    -- Например, логируем нажатие кнопки "Утвердить заявку" на странице
    apex_json.initialize_clob_output;
    apex_json.open_object;
    apex_json.write('order_id',   :P15_ORDER_ID);
    apex_json.write('new_status', 'APPROVED');
    apex_json.write('comment',    :P15_APPROVE_COMMENT);
    apex_json.close_object;
    l_details := apex_json.get_clob_output;
    apex_json.free_clob_output;

    pkg_opensearch_logger.log_event(
        p_level      => 'INFO',
        p_message    => 'Заявка утверждена пользователем',
        p_source     => 'APEX_UI',
        p_extra_json => l_details
    );
END;




4. Прием логов из браузера (APEX 22.2 JavaScript -> PL/SQL -> OpenSearch)

Связка Ajax Callback на Странице 0 (LOG_TO_OPENSEARCH) + глобальный JS-перехватчик ошибок:

PL/SQL (Ajax Callback LOG_TO_OPENSEARCH на Page 0):

DECLARE
    l_client_clob CLOB;
BEGIN
    dbms_lob.createtemporary(l_client_clob, TRUE);
    FOR i IN 1 .. apex_application.g_f01.count LOOP
        dbms_lob.writeappend(l_client_clob, length(apex_application.g_f01(i)), apex_application.g_f01(i));
    END LOOP;

    pkg_opensearch_logger.log_event(
        p_level      => nvl(apex_application.g_x01, 'ERROR'),
        p_message    => nvl(apex_application.g_x02, 'Client JS Log'),
        p_source     => 'APEX_JS',
        p_extra_json => l_client_clob
    );

    dbms_lob.freetemporary(l_client_clob);

    apex_json.open_object;
    apex_json.write('status', 'ok');
    apex_json.close_object;
END;


JavaScript (в Global Page или общем JS-файле приложения):
window.appLogger = {
    send: function(level, message, details = {}) {
        const jsonStr = JSON.stringify({
            url: window.location.href,
            userAgent: navigator.userAgent,
            details: details
        });

        const chunks = [];
        for (let i = 0; i < jsonStr.length; i += 30000) {
            chunks.push(jsonStr.substring(i, i + 30000));
        }

        apex.server.process("LOG_TO_OPENSEARCH", {
            x01: level,
            x02: message,
            f01: chunks
        }, {
            dataType: "json",
            loadingIndicator: null
        });
    },
    info:  function(msg, details) { this.send("INFO", msg, details); },
    warn:  function(msg, details) { this.send("WARN", msg, details); },
    error: function(msg, details) { this.send("ERROR", msg, details); }
};

// Автоматический перехват всех необработанных JS-ошибок на странице
window.addEventListener("error", function(e) {
    window.appLogger.error(e.message, {
        file: e.filename,
        line: e.lineno,
        col: e.colno,
        stack: e.error ? e.error.stack : null
    });
});





5. В фоновых заданиях (DBMS_SCHEDULER)

Поскольку у фоновых джобов нет сессии APEX, пакет автоматически запишет db_user и module вместо app_user:
BEGIN
    pkg_opensearch_logger.log_event(
        p_level  => 'INFO',
        p_message => 'Старт ночной синхронизации остатков',
        p_source => 'JOB_SYNC_STOCK'
    );

    -- Логика джоба...

    pkg_opensearch_logger.log_event(
        p_level      => 'INFO',
        p_message    => 'Синхронизация завершена',
        p_source     => 'JOB_SYNC_STOCK',
        p_extra_json => '{"processed_rows": 15420, "errors": 0}'
    );
EXCEPTION
    WHEN OTHERS THEN
        pkg_opensearch_logger.log_event(
            p_level      => 'ERROR',
            p_message    => 'Сбой ночного джоба: ' || SQLERRM,
            p_source     => 'JOB_SYNC_STOCK',
            p_extra_json => '{"backtrace": "' || replace(dbms_utility.format_error_backtrace, '"', '\"') || '"}'
        );
        RAISE;
END;
/




6. В триггерах таблиц (аудит критических изменений)

Позволяет мгновенно отслеживать в OpenSearch, кто и когда изменил критичные данные (например, настройки или роли):

CREATE OR REPLACE TRIGGER trg_users_audit_os
    AFTER UPDATE OF role_code, is_active ON app_users
    FOR EACH ROW
DECLARE
    l_diff CLOB;
BEGIN
    apex_json.initialize_clob_output;
    apex_json.open_object;
    apex_json.write('target_user_id', :NEW.user_id);
    apex_json.write('old_role',       :OLD.role_code);
    apex_json.write('new_role',       :NEW.role_code);
    apex_json.write('old_active',     :OLD.is_active);
    apex_json.write('new_active',     :NEW.is_active);
    apex_json.close_object;
    l_diff := apex_json.get_clob_output;
    apex_json.free_clob_output;

    pkg_opensearch_logger.log_event(
        p_level      => 'WARN',
        p_message    => 'Изменены права учетной записи',
        p_source     => 'DB_TRIGGER_AUDIT',
        p_extra_json => l_diff
    );
END;
/



7. Глобальный перехватчик ошибок всего приложения APEX (Error Handling Function)

В APEX 22.2 можно указать единую функцию обработки ошибок в Shared Components > Application Definition > Error Handling Function. Тогда любая необработанная ошибка SQL/PL/SQL на любой странице автоматически улетит в OpenSearch:
CREATE OR REPLACE FUNCTION apex_global_error_handler (
    p_error IN apex_error.t_error
) RETURN apex_error.t_error_result IS
    l_result     apex_error.t_error_result;
    l_error_json CLOB;
BEGIN
    l_result := apex_error.init_error_result(p_error => p_error);

    -- Логируем только внутренние ошибки (не ошибки пользовательской валидации)
    IF p_error.is_internal_error THEN
        apex_json.initialize_clob_output;
        apex_json.open_object;
        apex_json.write('ora_sqlcode',      p_error.ora_sqlcode);
        apex_json.write('ora_sqlerrm',      p_error.ora_sqlerrm);
        apex_json.write('component_type',   p_error.component.type);
        apex_json.write('component_name',   p_error.component.name);
        apex_json.write('error_backtrace',  p_error.error_backtrace);
        apex_json.close_object;
        l_error_json := apex_json.get_clob_output;
        apex_json.free_clob_output;

        pkg_opensearch_logger.log_event(
            p_level      => 'ERROR',
            p_message    => 'APEX Internal Error: ' || p_error.message,
            p_source     => 'APEX_ERROR_HANDLER',
            p_extra_json => l_error_json
        );
    END IF;

    RETURN l_result;
END;
/
