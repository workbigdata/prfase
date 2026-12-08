DECLARE
    l_client_clob    CLOB;
    l_payload        CLOB;
    l_response       CLOB;
    l_opensearch_url VARCHAR2(500) := 'https://your-opensearch-endpoint:9200/apex-js-logs/_doc';
    l_json_values    apex_json.t_values;
BEGIN
    -- 1. Reassemble f01 chunks into a single CLOB
    dbms_lob.createtemporary(l_client_clob, TRUE);
    FOR i IN 1 .. apex_application.g_f01.count LOOP
        dbms_lob.writeappend(l_client_clob, length(apex_application.g_f01(i)), apex_application.g_f01(i));
    END LOOP;

    -- 2. Parse incoming JSON so fields are searchable in OpenSearch
    apex_json.parse(l_json_values, l_client_clob);

    -- 3. Build enriched OpenSearch document
    apex_json.initialize_clob_output;
    apex_json.open_object;
    apex_json.write('@timestamp', to_char(systimestamp AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"'));
    apex_json.write('app_id',     :APP_ID);
    apex_json.write('page_id',    :APP_PAGE_ID);
    apex_json.write('app_user',   :APP_USER);
    apex_json.write('session_id', :APP_SESSION);
    apex_json.write('level',      apex_json.get_varchar2(p_values => l_json_values, p_path => 'level'));
    apex_json.write('message',    apex_json.get_varchar2(p_values => l_json_values, p_path => 'message'));
    apex_json.write('url',        apex_json.get_varchar2(p_values => l_json_values, p_path => 'url'));
    apex_json.write('user_agent', apex_json.get_varchar2(p_values => l_json_values, p_path => 'userAgent'));
    apex_json.write('client_raw', l_client_clob);
    apex_json.close_object;

    l_payload := apex_json.get_clob_output;
    apex_json.free_clob_output;
    dbms_lob.freetemporary(l_client_clob);

    -- 4. Send to OpenSearch using APEX 22.2 Web Credentials
    apex_web_service.g_request_headers.delete();
    apex_web_service.g_request_headers(1).name  := 'Content-Type';
    apex_web_service.g_request_headers(1).value := 'application/json';

    l_response := apex_web_service.make_rest_request(
        p_url                  => l_opensearch_url,
        p_http_method          => 'POST',
        p_body                 => l_payload,
        p_transfer_timeout     => 5, -- Keep timeout low so slow OpenSearch responses don't hang DB sessions
        p_credential_static_id => 'OPENSEARCH_CREDENTIALS'
    );

    apex_json.open_object;
    apex_json.write('status', 'ok');
    apex_json.close_object;
EXCEPTION
    WHEN OTHERS THEN
        IF dbms_lob.istemporary(l_client_clob) = 1 THEN
            dbms_lob.freetemporary(l_client_clob);
        END IF;
        apex_json.open_object;
        apex_json.write('status', 'error');
        apex_json.close_object;
END;



window.appLogger = {
    send: function(level, message, details = {}) {
        const payloadStr = JSON.stringify({
            level: level,
            message: message,
            url: window.location.href,
            userAgent: navigator.userAgent,
            details: details
        });

        // Split into 30,000-char chunks to bypass the 32KB VARCHAR2 limit in APEX 22.2
        const chunks = [];
        for (let i = 0; i < payloadStr.length; i += 30000) {
            chunks.push(payloadStr.substring(i, i + 30000));
        }

        apex.server.process(
            "LOG_TO_OPENSEARCH",
            { f01: chunks },
            {
                dataType: "json",
                loadingIndicator: null,
                error: function(jqXHR, textStatus, errorThrown) {
                    console.warn("OpenSearch log failed:", errorThrown);
                }
            }
        );
    },

    info:  function(msg, details) { this.send("INFO", msg, details); },
    warn:  function(msg, details) { this.send("WARN", msg, details); },
    error: function(msg, details) { this.send("ERROR", msg, details); }
};
