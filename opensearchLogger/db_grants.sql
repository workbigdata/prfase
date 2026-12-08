-- 1. Права на пакет UTL_HTTP
GRANT EXECUTE ON utl_http TO my_app_schema;

-- 2. Разрешение в сетевом ACL (Oracle 12c / 19c / 21c)
BEGIN
    dbms_network_acl_admin.append_host_ace(
        host       => 'your-opensearch-host',
        lower_port => 9200,
        upper_port => 9200,
        ace        => xs$ace_type(
            privilege_list => xs$name_list('http'),
            principal_name => 'MY_APP_SCHEMA',
            principal_type => xs_acl.ptype_db
        )
    );
END;
/
