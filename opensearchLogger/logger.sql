CREATE OR REPLACE PACKAGE pkg_opensearch_logger AS

    PROCEDURE log_event (
        p_level      IN VARCHAR2,               -- 'INFO', 'WARN', 'ERROR'
        p_message    IN VARCHAR2,               -- Текст сообщения
        p_source     IN VARCHAR2 DEFAULT 'PLSQL', -- Источник (например, 'JS', 'PLSQL', 'JOB')
        p_extra_json IN CLOB     DEFAULT NULL   -- Дополнительный JSON (стек ошибок, параметры)
    );

    PROCEDURE log_info  (p_message IN VARCHAR2, p_extra_json IN CLOB DEFAULT NULL);
    PROCEDURE log_warn  (p_message IN VARCHAR2, p_extra_json IN CLOB DEFAULT NULL);
    PROCEDURE log_error (p_message IN VARCHAR2, p_extra_json IN CLOB DEFAULT NULL);

END pkg_opensearch_logger;
/

CREATE OR REPLACE PACKAGE BODY pkg_opensearch_logger AS

    -- Настройки подключения (в продакшене лучше вынести в таблицу настроек)
    c_opensearch_url CONSTANT VARCHAR2(500) := 'https://your-opensearch-host:9200/apex-logs/_doc';
    c_username       CONSTANT VARCHAR2(100) := 'admin';
    c_password       CONSTANT VARCHAR2(100) := 'YourSecretPassword';
    c_wallet_path    CONSTANT VARCHAR2(255) := 'file:/path/to/oracle/wallet'; -- Если используется HTTPS
    c_wallet_pwd     CONSTANT VARCHAR2(100) := 'WalletPassword';
    c_timeout_sec    CONSTANT PLS_INTEGER   := 5; -- Короткий таймаут, чтобы не вешать сессию

    PROCEDURE send_http_post (p_payload IN CLOB) IS
        l_req         utl_http.req;
        l_resp        utl_http.resp;
        l_buffer      VARCHAR2(32767);
        l_offset      PLS_INTEGER := 1;
        l_amount      PLS_INTEGER := 8000; -- Читаем по 8000 символов (безопасно для UTF-8)
        l_len         PLS_INTEGER;
        l_resp_text   VARCHAR2(32767);
    BEGIN
        -- Устанавливаем таймаут ожидания ответа
        utl_http.set_transfer_timeout(c_timeout_sec);

        -- Если HTTPS, подключаем Oracle Wallet
        IF lower(c_opensearch_url) LIKE 'https://%' THEN
            utl_http.set_wallet(c_wallet_path, c_wallet_pwd);
        END IF;

        -- Открываем соединение
        l_req := utl_http.begin_request(
            url          => c_opensearch_url,
            method       => 'POST',
            http_version => 'HTTP/1.1'
        );

        -- Заголовки и Basic Auth
        utl_http.set_authentication(l_req, c_username, c_password);
        utl_http.set_header(l_req, 'Content-Type', 'application/json; charset=utf-8');
        utl_http.set_header(l_req, 'Transfer-Encoding', 'chunked');

        -- Отправляем CLOB по частям (обход лимита 32KB)
        l_len := dbms_lob.getlength(p_payload);
        WHILE l_offset <= l_len LOOP
            dbms_lob.read(p_payload, l_amount, l_offset, l_buffer);
            utl_http.write_text(l_req, l_buffer);
            l_offset := l_offset + l_amount;
        END LOOP;

        -- Получаем ответ и обязательно закрываем соединение
        l_resp := utl_http.get_response(l_req);
        BEGIN
            LOOP
                utl_http.read_text(l_resp, l_resp_text, 32767);
            END LOOP;
        EXCEPTION
            WHEN utl_http.end_of_body THEN
                NULL;
        END;
        utl_http.end_response(l_resp);

    EXCEPTION
        WHEN OTHERS THEN
            -- Закрываем ресурсы при ошибке, чтобы не утекали HTTP-соединения
            IF l_resp.status_code IS NOT NULL THEN
                utl_http.end_response(l_resp);
            END IF;
            -- Логирование не должно ломать основную бизнес-логику,
            -- при необходимости можно писать ошибку в локальную таблицу логов
            NULL;
    END send_http_post;

    PROCEDURE log_event (
        p_level      IN VARCHAR2,
        p_message    IN VARCHAR2,
        p_source     IN VARCHAR2 DEFAULT 'PLSQL',
        p_extra_json IN CLOB     DEFAULT NULL
    ) IS
        l_payload CLOB;
    BEGIN
        -- Формируем JSON через APEX_JSON (работает и без открытой APEX-сессии)
        apex_json.initialize_clob_output;
        apex_json.open_object;
        apex_json.write('@timestamp', to_char(systimestamp AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"'));
        apex_json.write('level',      upper(p_level));
        apex_json.write('source',     p_source);
        apex_json.write('message',    p_message);

        -- Если вызов идет из APEX, автоматически добавим контекст пользователя и страницы
        IF v('APP_ID') IS NOT NULL THEN
            apex_json.write('app_id',     v('APP_ID'));
            apex_json.write('page_id',    v('APP_PAGE_ID'));
            apex_json.write('app_user',   v('APP_USER'));
            apex_json.write('session_id', v('APP_SESSION'));
        ELSE
            apex_json.write('db_user',    sys_context('USERENV', 'SESSION_USER'));
            apex_json.write('module',     sys_context('USERENV', 'MODULE'));
        END IF;

        IF p_extra_json IS NOT NULL THEN
            apex_json.write('details', p_extra_json);
        END IF;

        apex_json.close_object;

        l_payload := apex_json.get_clob_output;
        apex_json.free_clob_output;

        send_http_post(l_payload);
    END log_event;

    PROCEDURE log_info  (p_message IN VARCHAR2, p_extra_json IN CLOB DEFAULT NULL) IS
    BEGIN
        log_event('INFO', p_message, 'PLSQL', p_extra_json);
    END;

    PROCEDURE log_warn  (p_message IN VARCHAR2, p_extra_json IN CLOB DEFAULT NULL) IS
    BEGIN
        log_event('WARN', p_message, 'PLSQL', p_extra_json);
    END;

    PROCEDURE log_error (p_message IN VARCHAR2, p_extra_json IN CLOB DEFAULT NULL) IS
    BEGIN
        log_event('ERROR', p_message, 'PLSQL', p_extra_json);
    END;

END pkg_opensearch_logger;
/
