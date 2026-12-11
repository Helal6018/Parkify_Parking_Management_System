-- =====================================================================
-- Parkify - Smart Parking Management System
-- 00_create_database.sql
-- Run this while connected to the default "postgres" database.
-- =====================================================================

DROP DATABASE IF EXISTS parkify;
CREATE DATABASE parkify
    WITH ENCODING 'UTF8'
         TEMPLATE template0;
