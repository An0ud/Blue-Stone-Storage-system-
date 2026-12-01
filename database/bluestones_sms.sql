
-- =====================================================================
-- Blue Stones Storage System: database schema
-- 14 tables, 3 views, 5 triggers.
-- Works on MySQL 8.0.16+ and MariaDB 10.4+ (both enforce CHECK rules).
--
-- Setup:
--   1. Create the database (once, as root):
--        CREATE DATABASE bluestones_sms CHARACTER SET utf8mb4;
--   2. Import this file into it:
--        mysql -u root -p bluestones_sms < schema.sql
--      or in phpMyAdmin: open bluestones_sms > SQL tab > paste > Go.
--
-- To wipe an existing copy first, run reset.sql (this deletes all data).
--
-- All times are stored in UTC (the PHP connection runs SET time_zone = '+00:00').
-- The PHP connection should also use READ COMMITTED (see trg_check_stock).
-- =====================================================================
 
-- ---------- 1. PEOPLE ----------------------------------------------
 
-- The role is a short fixed list, so it lives on the user (no separate roles table).
CREATE TABLE users (
  id                   INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  full_name            VARCHAR(100) NOT NULL,
  email                VARCHAR(150) NOT NULL UNIQUE,
  password_hash        VARCHAR(255) NOT NULL,           -- PHP password_hash(), never plain text
  role                 ENUM('manager','ops_manager','declaration_officer','operations_officer',
                            'escort','business_dev','admin') NOT NULL,
  position_title       VARCHAR(120) NULL,
  phone                VARCHAR(30)  NULL,               -- optional work contact
  active               TINYINT(1)   NOT NULL DEFAULT 1, -- switch off, never delete
  must_change_password TINYINT(1)   NOT NULL DEFAULT 1,
  failed_attempts      TINYINT UNSIGNED NOT NULL DEFAULT 0,
  locked_until         DATETIME NULL,
  last_login_at        DATETIME NULL,
  created_at           DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
-- Deliberately NOT stored: national ID numbers, age, ward.
 
CREATE TABLE clients (
  id          INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  name        VARCHAR(150) NOT NULL,
  client_type ENUM('hotel','sme','diaspora','other') NOT NULL DEFAULT 'other',
  phone       VARCHAR(30)  NULL,
  email       VARCHAR(150) NULL,
  created_at  DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  INDEX idx_clients_name (name)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
 
-- ---------- 2. SHIPMENTS, ORDERS AND GOODS -------------------------
 
CREATE TABLE shipments (
  id               INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  shipment_no      VARCHAR(30) NOT NULL UNIQUE,
  shipment_type    ENUM('full','lcl') NOT NULL,
  status           ENUM('booked','sailing','arrived','cleared') NOT NULL DEFAULT 'booked',
  container_no     VARCHAR(30) NULL,
  doc_ref          VARCHAR(50) NULL,                    -- bill of lading / air waybill
  expected_arrival DATE NULL,
  managed_by       INT UNSIGNED NOT NULL,
  created_at       DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  FOREIGN KEY (managed_by) REFERENCES users(id),
  INDEX idx_shipments_status (status, expected_arrival)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
 
CREATE TABLE orders (
  id               INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  order_no         VARCHAR(20) NOT NULL UNIQUE,
  client_id        INT UNSIGNED NOT NULL,
  shipment_id      INT UNSIGNED NULL,                   -- LCL grouping: many orders, one container
  supplier_name    VARCHAR(150) NULL,                   -- who the goods come from
  supplier_country VARCHAR(60)  NULL,
  status           ENUM('placed','in_transit','at_hub','dispatched','delivered','cancelled')
                   NOT NULL DEFAULT 'placed',
  created_by       INT UNSIGNED NOT NULL,
  owner_id         INT UNSIGNED NULL,                   -- officer responsible for the order
  created_at       DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  delivered_at     DATETIME NULL,
  FOREIGN KEY (client_id)   REFERENCES clients(id),
  FOREIGN KEY (shipment_id) REFERENCES shipments(id),
  FOREIGN KEY (created_by)  REFERENCES users(id),
  FOREIGN KEY (owner_id)    REFERENCES users(id),
  INDEX idx_orders_status (status, created_at),
  INDEX idx_orders_client (client_id),
  -- delivered_at is set if and only if the order is delivered
  CHECK ((status = 'delivered') = (delivered_at IS NOT NULL))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
 
-- The goods on an order.
CREATE TABLE items (
  id             INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  order_id       INT UNSIGNED NOT NULL,
  description    VARCHAR(200) NOT NULL,
  quantity       INT NOT NULL,
  unit           VARCHAR(20)  NOT NULL DEFAULT 'pcs',
  cbm            DECIMAL(8,3) NULL,                     -- volume, for LCL grouping
  item_condition ENUM('good','damaged','missing') NOT NULL DEFAULT 'good',
  FOREIGN KEY (order_id) REFERENCES orders(id),
  INDEX idx_items_order (order_id),
  CHECK (quantity > 0),
  CHECK (cbm IS NULL OR cbm >= 0)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
 
-- ---------- 3. STOCK ------------------------------------------------
 
CREATE TABLE locations (
  id          INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  code        VARCHAR(20) NOT NULL UNIQUE,              -- e.g. A-01-1 (zone-rack-shelf)
  zone        VARCHAR(20) NOT NULL,
  description VARCHAR(100) NULL,
  active      TINYINT(1) NOT NULL DEFAULT 1
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
 
-- Every receive, move and dispatch is one row. Rows are never changed or deleted;
-- stock on hand is worked out from them (see view stock_on_hand).
CREATE TABLE stock_movements (
  id               BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  item_id          INT UNSIGNED NOT NULL,
  movement_type    ENUM('receive','move','dispatch') NOT NULL,
  quantity         INT NOT NULL,
  from_location_id INT UNSIGNED NULL,
  to_location_id   INT UNSIGNED NULL,
  moved_by         INT UNSIGNED NOT NULL,
  moved_at         DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  note             VARCHAR(255) NULL,
  FOREIGN KEY (item_id)          REFERENCES items(id),
  FOREIGN KEY (from_location_id) REFERENCES locations(id),
  FOREIGN KEY (to_location_id)   REFERENCES locations(id),
  FOREIGN KEY (moved_by)         REFERENCES users(id),
  INDEX idx_movements_item (item_id, moved_at),
  CHECK (quantity > 0),
  -- receive: only a destination | move: both, and different | dispatch: only a source
  CHECK (
       (movement_type = 'receive'  AND from_location_id IS NULL     AND to_location_id IS NOT NULL)
    OR (movement_type = 'move'     AND from_location_id IS NOT NULL AND to_location_id IS NOT NULL
                                   AND from_location_id <> to_location_id)
    OR (movement_type = 'dispatch' AND from_location_id IS NOT NULL AND to_location_id IS NULL)
  )
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
 
-- ---------- 4. CLEARING, TRANSPORT AND MONEY ------------------------
 
-- Declarations, permits and manifests share one table; "kind" says which.
-- A manifest belongs to a shipment, the others to an order, so one of the two is enough.
CREATE TABLE clearances (
  id           INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  kind         ENUM('declaration','permit','manifest') NOT NULL,
  order_id     INT UNSIGNED NULL,
  shipment_id  INT UNSIGNED NULL,
  authority    ENUM('TRA','ZRA','BPRA','OTHER') NULL,   -- who it is filed with
  doc_type     VARCHAR(60) NULL,                        -- import/export/transit, or the permit type
  reference_no VARCHAR(40) NULL,
  status       ENUM('draft','submitted','approved','paid','cleared','rejected','expired')
               NOT NULL DEFAULT 'draft',
  applied_on   DATE NULL,
  expires_on   DATE NULL,
  handled_by   INT UNSIGNED NOT NULL,
  created_at   DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  FOREIGN KEY (order_id)    REFERENCES orders(id),
  FOREIGN KEY (shipment_id) REFERENCES shipments(id),
  FOREIGN KEY (handled_by)  REFERENCES users(id),
  INDEX idx_clearances_order (order_id, kind),
  INDEX idx_clearances_status (status),
  INDEX idx_clearances_expiry (expires_on),
  CHECK (order_id IS NOT NULL OR shipment_id IS NOT NULL)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
 
CREATE TABLE trips (
  id            INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  order_id      INT UNSIGNED NOT NULL,
  vehicle_no    VARCHAR(30) NULL,
  escort_id     INT UNSIGNED NOT NULL,
  planned_by    INT UNSIGNED NOT NULL,
  origin        VARCHAR(120) NOT NULL,
  destination   VARCHAR(120) NOT NULL,
  promised_date DATE NULL,
  receiver_name VARCHAR(100) NULL,                      -- who signed for the goods
  status        ENUM('planned','in_transit','delivered','problem') NOT NULL DEFAULT 'planned',
  departed_at   DATETIME NULL,
  arrived_at    DATETIME NULL,
  note          VARCHAR(255) NULL,
  FOREIGN KEY (order_id)   REFERENCES orders(id),
  FOREIGN KEY (escort_id)  REFERENCES users(id),
  FOREIGN KEY (planned_by) REFERENCES users(id),
  INDEX idx_trips_escort (escort_id, status),
  INDEX idx_trips_order (order_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
 
CREATE TABLE invoices (
  id           INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  order_id     INT UNSIGNED NOT NULL,
  invoice_no   VARCHAR(30)  NOT NULL UNIQUE,
  invoice_type ENUM('service_fee','duty_recharge','transport','other') NOT NULL,
  authority    ENUM('TRA','ZRA','BPRA','OTHER') NULL,
  amount       DECIMAL(12,2) NOT NULL,
  currency     CHAR(3) NOT NULL DEFAULT 'USD',
  status       ENUM('draft','sent','paid','overdue','cancelled') NOT NULL DEFAULT 'draft',
  issued_by    INT UNSIGNED NOT NULL,
  issued_at    DATETIME NULL,
  due_date     DATE NULL,
  paid_at      DATETIME NULL,
  FOREIGN KEY (order_id)  REFERENCES orders(id),
  FOREIGN KEY (issued_by) REFERENCES users(id),
  INDEX idx_invoices_order (order_id),
  INDEX idx_invoices_status (status, due_date),
  CHECK (amount >= 0),
  CHECK (currency IN ('USD','TZS')),
  -- paid_at is set if and only if the invoice is paid
  CHECK ((status = 'paid') = (paid_at IS NOT NULL))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
 
CREATE TABLE documents (
  id           INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  order_id     INT UNSIGNED NULL,
  shipment_id  INT UNSIGNED NULL,
  clearance_id INT UNSIGNED NULL,
  trip_id      INT UNSIGNED NULL,
  doc_type     ENUM('declaration','permit','manifest','packing_list','invoice','delivery_photo','other')
               NOT NULL,
  file_path    VARCHAR(255) NOT NULL,
  uploaded_by  INT UNSIGNED NOT NULL,
  uploaded_at  DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  FOREIGN KEY (order_id)     REFERENCES orders(id),
  FOREIGN KEY (shipment_id)  REFERENCES shipments(id),
  FOREIGN KEY (clearance_id) REFERENCES clearances(id),
  FOREIGN KEY (trip_id)      REFERENCES trips(id),
  FOREIGN KEY (uploaded_by)  REFERENCES users(id),
  INDEX idx_documents_order (order_id),
  -- every document must belong to something
  CHECK (order_id IS NOT NULL OR shipment_id IS NOT NULL OR clearance_id IS NOT NULL OR trip_id IS NOT NULL)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
 
-- ---------- 5. DAILY WORK AND COMMUNICATION -------------------------
 
-- Follow-up tasks and flagged issues share one table; "kind" says which.
-- Every row has someone responsible (assigned_to). Status "done" means closed.
CREATE TABLE tasks (
  id           INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  kind         ENUM('task','issue') NOT NULL DEFAULT 'task',
  title        VARCHAR(150) NOT NULL,
  description  TEXT NULL,
  order_id     INT UNSIGNED NULL,
  item_id      INT UNSIGNED NULL,
  trip_id      INT UNSIGNED NULL,
  assigned_to  INT UNSIGNED NOT NULL,
  created_by   INT UNSIGNED NOT NULL,
  due_date     DATE NULL,
  status       ENUM('todo','doing','done') NOT NULL DEFAULT 'todo',
  created_at   DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  completed_at DATETIME NULL,
  FOREIGN KEY (order_id)    REFERENCES orders(id),
  FOREIGN KEY (item_id)     REFERENCES items(id),
  FOREIGN KEY (trip_id)     REFERENCES trips(id),
  FOREIGN KEY (assigned_to) REFERENCES users(id),
  FOREIGN KEY (created_by)  REFERENCES users(id),
  INDEX idx_tasks_assignee (assigned_to, status, due_date),
  INDEX idx_tasks_order (order_id),
  -- completed_at is set if and only if the task is done
  CHECK ((status = 'done') = (completed_at IS NOT NULL))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
 
-- Team chat and the log of updates sent to clients share one table.
-- A client update (kind = 'client_update') always has an order and a channel.
CREATE TABLE messages (
  id           BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  kind         ENUM('chat','client_update') NOT NULL DEFAULT 'chat',
  order_id     INT UNSIGNED NULL,
  sender_id    INT UNSIGNED NOT NULL,
  recipient_id INT UNSIGNED NULL,                       -- empty = visible to the whole team
  channel      ENUM('whatsapp','email','phone','visit') NULL,
  body         VARCHAR(2000) NOT NULL,
  sent_at      DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  FOREIGN KEY (order_id)     REFERENCES orders(id),
  FOREIGN KEY (sender_id)    REFERENCES users(id),
  FOREIGN KEY (recipient_id) REFERENCES users(id),
  INDEX idx_messages_order (order_id, sent_at),
  INDEX idx_messages_inbox (recipient_id, sent_at),
  CHECK ((kind = 'client_update') = (channel IS NOT NULL)),
  CHECK (kind <> 'client_update' OR order_id IS NOT NULL)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
 
CREATE TABLE audit_log (
  id          BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  user_id     INT UNSIGNED NULL,
  action      VARCHAR(40) NOT NULL,                     -- e.g. login, order_created, stock_receive
  table_name  VARCHAR(40) NULL,
  record_id   BIGINT UNSIGNED NULL,
  details     JSON NULL,
  ip          VARCHAR(45) NULL,
  created_at  DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  FOREIGN KEY (user_id) REFERENCES users(id),
  INDEX idx_audit_table (table_name, record_id),
  INDEX idx_audit_user (user_id, created_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
 
-- ---------- 6. VIEWS ------------------------------------------------
 
-- How many of each item sit on each shelf right now.
CREATE VIEW stock_on_hand AS
SELECT item_id, location_id, CAST(SUM(delta) AS SIGNED) AS quantity
FROM (
  SELECT item_id, to_location_id AS location_id,  quantity AS delta
    FROM stock_movements WHERE to_location_id IS NOT NULL
  UNION ALL
  SELECT item_id, from_location_id AS location_id, -quantity AS delta
    FROM stock_movements WHERE from_location_id IS NOT NULL
) m
GROUP BY item_id, location_id
HAVING SUM(delta) <> 0;
 
-- One readable list for the "Search stock" screen.
CREATE VIEW stock_overview AS
SELECT c.name AS client, o.order_no, i.id AS item_id, i.description,
       l.id AS location_id, l.code AS shelf, s.quantity, i.unit
FROM stock_on_hand s
JOIN items i     ON i.id = s.item_id
JOIN orders o    ON o.id = i.order_id
JOIN clients c   ON c.id = o.client_id
JOIN locations l ON l.id = s.location_id;
 
-- Numbers for the manager's scorecard.
CREATE VIEW scorecard AS
SELECT
  (SELECT COUNT(*) FROM orders     WHERE status NOT IN ('delivered','cancelled'))  AS open_orders,
  (SELECT COUNT(*) FROM shipments  WHERE status <> 'cleared')                      AS active_shipments,
  (SELECT COUNT(*) FROM orders     WHERE status = 'delivered'
                                     AND delivered_at >= UTC_TIMESTAMP() - INTERVAL 30 DAY) AS delivered_30d,
  (SELECT COUNT(*) FROM tasks      WHERE kind = 'issue' AND status <> 'done')      AS open_issues,
  (SELECT COUNT(*) FROM tasks      WHERE kind = 'task' AND status <> 'done'
                                     AND due_date < UTC_DATE())                    AS overdue_tasks,
  (SELECT COUNT(*) FROM clearances WHERE status IN ('draft','submitted'))          AS clearances_pending;
 
-- ---------- 7. RULES THE DATABASE ENFORCES ON ITS OWN ---------------
-- (The DELIMITER lines are understood by the mysql client and by phpMyAdmin.
--  In phpMyAdmin keep the Delimiter box under the text area set to ;)
 
-- 1. You cannot move or dispatch more than is on that shelf.
DELIMITER $$
CREATE TRIGGER trg_check_stock BEFORE INSERT ON stock_movements
FOR EACH ROW
BEGIN
  DECLARE locked_id INT UNSIGNED;
  DECLARE on_shelf  INT;
  DECLARE msg       VARCHAR(200);
 
  IF NEW.movement_type IN ('move','dispatch') THEN
    -- Lock this item's row: one person at a time per item, so two phones cannot
    -- both take the last unit. The lock ends when the transaction ends, so the
    -- PHP code must insert movements inside a transaction.
    SELECT id INTO locked_id FROM items WHERE id = NEW.item_id FOR UPDATE;
 
    -- Read the movements after the lock is held. Run the PHP connection with
    -- READ COMMITTED so this read always sees the newest committed movements.
    SELECT COALESCE(
             SUM(CASE WHEN to_location_id   = NEW.from_location_id THEN quantity ELSE 0 END)
           - SUM(CASE WHEN from_location_id = NEW.from_location_id THEN quantity ELSE 0 END), 0)
      INTO on_shelf
      FROM stock_movements
     WHERE item_id = NEW.item_id;
 
    IF on_shelf < NEW.quantity THEN
      SET msg = CONCAT('Not enough stock on that shelf: ', on_shelf,
                       ' on hand, ', NEW.quantity, ' requested');
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = msg;
    END IF;
  END IF;
END$$
DELIMITER ;
 
-- 2. Stock movements and the audit log are history: no edits, no deletes.
CREATE TRIGGER trg_movements_no_update BEFORE UPDATE ON stock_movements
FOR EACH ROW SIGNAL SQLSTATE '45000'
  SET MESSAGE_TEXT = 'stock_movements is history and cannot be changed or deleted';
 
CREATE TRIGGER trg_movements_no_delete BEFORE DELETE ON stock_movements
FOR EACH ROW SIGNAL SQLSTATE '45000'
  SET MESSAGE_TEXT = 'stock_movements is history and cannot be changed or deleted';
 
CREATE TRIGGER trg_audit_no_update BEFORE UPDATE ON audit_log
FOR EACH ROW SIGNAL SQLSTATE '45000'
  SET MESSAGE_TEXT = 'audit_log is history and cannot be changed or deleted';
 
CREATE TRIGGER trg_audit_no_delete BEFORE DELETE ON audit_log
FOR EACH ROW SIGNAL SQLSTATE '45000'
  SET MESSAGE_TEXT = 'audit_log is history and cannot be changed or deleted';
 
-- ---------- 8. DATABASE ACCOUNTS (least privilege) ------------------
-- Optional. Run once as root on the live server, after choosing real passwords.
-- Never commit real passwords to Git.
-- The app account can read and write rows but cannot DROP, ALTER or GRANT.
--
-- CREATE USER 'sms_app'@'localhost' IDENTIFIED BY 'CHOOSE_A_LONG_RANDOM_PASSWORD';
-- GRANT SELECT, INSERT, UPDATE, DELETE ON bluestones_sms.* TO 'sms_app'@'localhost';
-- CREATE USER 'sms_report'@'localhost' IDENTIFIED BY 'CHOOSE_ANOTHER_PASSWORD';
-- GRANT SELECT ON bluestones_sms.* TO 'sms_report'@'localhost';
-- FLUSH PRIVILEGES;