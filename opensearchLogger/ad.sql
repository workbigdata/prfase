DECLARE
  l_session  DBMS_LDAP.session;
  l_retval   PLS_INTEGER;
  l_attrs    DBMS_LDAP.string_collection;
  l_base     VARCHAR2(256) := 'DC=domeniu,DC=local'; -- Укажите ваш Base DN
  
  -- Исключение для перехвата ошибки лимита (ORA-31202)
  e_size_limit EXCEPTION;
  PRAGMA EXCEPTION_INIT(e_size_limit, -31202);

  -- Рекурсивная процедура поиска
  PROCEDURE search_ldap_chunk(p_prefix IN VARCHAR2) IS
    l_message DBMS_LDAP.message;
    l_entry   DBMS_LDAP.message;
    l_filter  VARCHAR2(256);
    l_chars   VARCHAR2(38) := 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-';
    l_res     PLS_INTEGER;
    l_vals    DBMS_LDAP.string_collection;
  BEGIN
    -- Фильтр: только люди (исключаем компьютеры) + текущий префикс
    l_filter := '(&(objectClass=user)(objectCategory=person)(sAMAccountName=' || p_prefix || '*))';

    l_res := DBMS_LDAP.search_s(
               ld       => l_session,
               base     => l_base,
               scope    => DBMS_LDAP.SCOPE_SUBTREE,
               filter   => l_filter,
               attrs    => l_attrs,
               attronly => 0,
               res      => l_message
             );

    -- Если запрос прошел успешно (меньше 1000 записей), читаем результаты
    l_entry := DBMS_LDAP.first_entry(ld => l_session, msg => l_message);
    WHILE l_entry IS NOT NULL LOOP
      l_vals := DBMS_LDAP.get_values(ld => l_session, ldapentry => l_entry, attr => 'sAMAccountName');
      
      IF l_vals.COUNT > 0 THEN
        -- ЗДЕСЬ ВАША ЛОГИКА (например, INSERT в таблицу)
        DBMS_OUTPUT.put_line(l_vals(0));
      END IF;
      
      l_entry := DBMS_LDAP.next_entry(ld => l_session, msg => l_entry);
    END LOOP;

    DBMS_LDAP.msgfree(lm => l_message);

  EXCEPTION
    WHEN e_size_limit THEN
      -- Если записей > 1000, освобождаем память и дробим префикс глубже (например, M -> MA, MB...)
      IF l_message IS NOT NULL THEN
        DBMS_LDAP.msgfree(lm => l_message);
      END IF;
      
      FOR i IN 1 .. LENGTH(l_chars) LOOP
        search_ldap_chunk(p_prefix || SUBSTR(l_chars, i, 1));
      END LOOP;
  END search_ldap_chunk;

BEGIN
  DBMS_LDAP.use_exception := TRUE;

  -- 1. Подключение к AD
  l_session := DBMS_LDAP.init(hostname => 'ad.domeniu.local', portnum => 389);
  l_retval  := DBMS_LDAP.simple_bind_s(ld => l_session, dn => 'CN=admin,DC=domeniu,DC=local', passwd => 'password');

  -- 2. Указываем нужные атрибуты
  l_attrs(1) := 'sAMAccountName';
  l_attrs(2) := 'mail';
  l_attrs(3) := 'displayName';

  -- 3. Запускаем поиск с пустым префиксом (он сразу упрется в 1000 и разобьется на A-Z, 0-9)
  search_ldap_chunk('');

  -- 4. Закрытие сессии
  l_retval := DBMS_LDAP.unbind_s(ld => l_session);
EXCEPTION
  WHEN OTHERS THEN
    IF l_session IS NOT NULL THEN
      l_retval := DBMS_LDAP.unbind_s(ld => l_session);
    END IF;
    RAISE;
END;
/
