# Blue-Stone-Storage-system-
A web app where every item, order and shipment is stored and recorded and has one record, one owner and one status.

# Blue Stones Storage System: Database
This is the database behind the Blue Stones storage system, which tracks goods coming through the Zanzibar hub, from the supplier's container to the client's door. It covers shipments and orders, shelf stock, customs clearance, deliveries and invoices, plus the daily tasks and messages the team uses to keep it all moving.

What's in this folder
schema.sql is the real thing: all 14 tables, 3 views and 5 triggers. If you only keep one file, keep this one.
reset.sql wipes the database clean so you can run schema.sql again. It deletes everything, so use it on a development copy only, never on live data.
What you need


Setting it up
 In phpMyAdmin: open bluestones_sms, go to the SQL tab, paste in the contents of schema.sql and click Go. Leave the Delimiter box under the text area set to ;, otherwise the triggers will not load.

If you need to start over, run reset.sql first and then schema.sql again.

What's inside

Tables: users, clients, shipments, orders, items, locations, stock_movements, clearances, trips, invoices, documents, tasks, messages, audit_log

Views:

stock_on_hand shows how many of each item are on each shelf right now.
stock_overview is the readable list behind the "Search stock" screen.
scorecard holds the numbers for the manager's dashboard.
Rules the database enforces by itself

The database does not trust the app to get these right. It checks them on its own:

You cannot move or dispatch more stock than is actually on the shelf.
Stock movements and the audit log are history. Once a row is written it cannot be edited or deleted.
Dates and statuses must agree: a delivered order has a delivery time, a paid invoice has a payment time, and a finished task has a completion time.
Notes for the PHP app
All times are stored in UTC, so run SET time_zone = '+00:00' on every connection.
Use the READ COMMITTED isolation level, and always insert stock movements inside a transaction. The stock check locks the item while it counts, and that lock only works inside a transaction.
Please don't commit

Real passwords, database exports that contain real data, or the PHP config file with the database login. Put that config file in .gitignore.