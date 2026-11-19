-- Rows via dblink
SET SERVEROUTPUT ON SIZE UNLIMITED
DECLARE
  v_cnt_19c NUMBER;
  v_cnt_11g NUMBER;
  v_owner   VARCHAR2(30) := 'ИМЯ_ВАШЕЙ_СХЕМЫ'; -- Имя схемы в ВЕРХНЕМ регистре
  v_dblink  VARCHAR2(128) := 'ИМЯ_DBLINK_НА_11G'; -- Имя вашего DB Link
  v_diff    NUMBER := 0;
BEGIN
  DBMS_OUTPUT.PUT_LINE('Начинаем сверку схемы ' || UPPER(v_owner) || '...');
  
  FOR r IN (
    SELECT table_name 
    FROM all_tables 
    WHERE owner = UPPER(v_owner)
      AND temporary = 'N'
      AND secondary = 'N'
    ORDER BY table_name
  ) LOOP
    EXECUTE IMMEDIATE 'SELECT COUNT(*) FROM "' || UPPER(v_owner) || '"."' || r.table_name || '"' INTO v_cnt_19c;
    EXECUTE IMMEDIATE 'SELECT COUNT(*) FROM "' || UPPER(v_owner) || '"."' || r.table_name || '"@' || v_dblink INTO v_cnt_11g;
    
    IF v_cnt_19c != v_cnt_11g THEN
      DBMS_OUTPUT.PUT_LINE('РАСХОЖДЕНИЕ в ' || r.table_name || ': 11g = ' || v_cnt_11g || ', 19c = ' || v_cnt_19c);
      v_diff := v_diff + 1;
    END IF;
  END LOOP;

  IF v_diff = 0 THEN
    DBMS_OUTPUT.PUT_LINE('УСПЕХ: Количество строк во всех таблицах полностью совпадает!');
  ELSE
    DBMS_OUTPUT.PUT_LINE('ВНИМАНИЕ: Найдено расхождений: ' || v_diff);
  END IF;
END;
/






SET SERVEROUTPUT ON SIZE UNLIMITED
DECLARE
  v_count NUMBER;
  v_owner VARCHAR2(30) := 'ИМЯ_ВАШЕЙ_СХЕМЫ'; -- Укажите имя схемы в ВЕРХНЕМ регистре
BEGIN
  FOR r IN (
    SELECT table_name 
    FROM all_tables 
    WHERE owner = UPPER(v_owner)
      AND temporary = 'N'
      AND secondary = 'N'
    ORDER BY table_name
  ) LOOP
    EXECUTE IMMEDIATE 'SELECT COUNT(*) FROM "' || UPPER(v_owner) || '"."' || r.table_name || '"' INTO v_count;
    DBMS_OUTPUT.PUT_LINE(RPAD(r.table_name, 35) || ' : ' || v_count);
  END LOOP;
END;
/
