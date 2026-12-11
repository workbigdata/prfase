CREATE OR REPLACE PACKAGE BODY pkg_opensearch_logger AS

    c_opensearch_url CONSTANT VARCHAR2(500) := 'https://local.dev';
    c_username       CONSTANT VARCHAR2(100) := 'admin';
    c_password       CONSTANT VARCHAR2(100) := 'YourSecretPassword';
    c_wallet_path    CONSTANT VARCHAR2(255) := 'file:/u01/app/oracle/wallet_opensearch';
    c_wallet_pwd     CONSTANT VARCHAR2(100) := NULL;
    c_timeout_sec    CONSTANT PLS_INTEGER   := 5;

    PROCEDURE send_http_post (p_payload IN CLOB) IS
        l_req         utl_http.req;
        l_resp        utl_http.resp;
        l_blob        BLOB;
        l_dest_off    INTEGER := 1;
        l_src_off     INTEGER := 1;
        l_lang_ctx    INTEGER := dbms_lob.default_lang_ctx;
        l_warning     INTEGER;
        l_raw_buf     RAW(32767);
        l_offset      PLS_INTEGER := 1;
        l_amount      PLS_INTEGER := 32767;
        l_blob_len    PLS_INTEGER;
        l_resp_text   VARCHAR2(32767);
    BEGIN
        dbms_lob.createtemporary(l_blob, TRUE);
        dbms_lob.converttoblob(
            dest_lob     => l_blob,
            src_clob     => p_payload,
            amount       => dbms_lob.lobmaxsize,
            dest_offset  => l_dest_off,
            src_offset   => l_src_off,
            blob_csid    => nls_charset_id('AL32UTF8'),
            lang_context => l_lang_ctx,
            warning      => l_warning
        );
        l_blob_len := dbms_lob.getlength(l_blob);

        utl_http.set_transfer_timeout(c_timeout_sec);

        IF lower(c_opensearch_url) LIKE 'https://%' THEN
            utl_http.set_wallet(c_wallet_path, c_wallet_pwd);
        END IF;

        l_req := utl_http.begin_request(c_opensearch_url, 'POST', 'HTTP/1.1');

        IF c_username IS NOT NULL THEN
            utl_http.set_authentication(l_req, c_username, c_password);
        END IF;

        utl_http.set_header(l_req, 'Content-Type', 'application/json; charset=utf-8');
        utl_http.set_header(l_req, 'Content-Length', l_blob_len);

        WHILE l_offset <= l_blob_len LOOP
            l_amount := 32767;
            dbms_lob.read(l_blob, l_amount, l_offset, l_raw_buf);
            utl_http.write_raw(l_req, l_raw_buf);
            l_offset := l_offset + l_amount;
        END LOOP;

        l_resp := utl_http.get_response(l_req);
        BEGIN
            LOOP
                utl_http.read_text(l_resp, l_resp_text, 32767);
            END LOOP;
        EXCEPTION
            WHEN utl_http.end_of_body THEN NULL;
        END;
        utl_http.end_response(l_resp);
        dbms_lob.freetemporary(l_blob);

    EXCEPTION
        WHEN OTHERS THEN
            IF dbms_lob.istemporary(l_blob) = 1 THEN
                dbms_lob.freetemporary(l_blob);
            END IF;
            IF l_resp.status_code IS NOT NULL THEN
                utl_http.end_response(l_resp);
            END IF;
            -- Выводим в DBMS_OUTPUT и APEX Debug для диагностики
            dbms_output.put_line('OpenSearch error: ' || SQLERRM || ' | ' || utl_http.get_detailed_sqlerrm);
            apex_debug.error('OpenSearch log error: %s | %s', SQLERRM, utl_http.get_detailed_sqlerrm);
    END send_http_post;

    PROCEDURE log_event (
        p_level      IN VARCHAR2,
        p_message    IN VARCHAR2,
        p_source     IN VARCHAR2 DEFAULT 'PLSQL',
        p_extra_json IN CLOB     DEFAULT NULL
    ) IS
        l_payload CLOB;
        l_extra   apex_json.t_values;
    BEGIN
        apex_json.initialize_clob_output;
        apex_json.open_object;
        apex_json.write('@timestamp', to_char(systimestamp AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"'));
        apex_json.write('level',      upper(p_level));
        apex_json.write('source',     p_source);
        apex_json.write('message',    p_message);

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
            IF p_extra_json IS JSON THEN
                apex_json.parse(l_extra, p_extra_json);
                apex_json.write('details', l_extra);
            ELSE
                apex_json.write('details_text', p_extra_json);
            END IF;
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
