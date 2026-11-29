-- ===========================================================================
-- ai-gateway-api 数据库升级脚本：v0.1.0 -> v0.2.0（MySQL 8+）
--
-- 适用：由 v0.1.0（产品 v0.9.0.0）升级到 v0.2.0（产品 v0.10.0.0）的存量库。
-- 新装库请直接执行 api_db_ddl_mysql.sql（含全部表与种子数据）。
--
-- 本版变更（相对 v0.1.0 母版 db_ddl.sql 的唯一差异）：
--   1. 新增表 access_log_conf（访问日志请求/响应头采集白名单，单行覆盖式）。
--      该表是 BFE mod_access_pb.data 中 access_header 段的数据源
--      （bfenetworks/bfe#1506），由 ai-gateway-api v0.2.0 的
--      OpenAPI GET/PUT /open-api/v1/access-log/config 维护，经 InnerAPI
--      GET /inner-api/v1/configs/mod-access-pb 下发给 conf-agent。
--
-- 无列级变更、无 DROP、无数据迁移：本脚本只建一张新表。
--
-- 使用说明：
--   1. 升级前建议备份数据库（本脚本不触碰既有数据，备份非强制）。
--   2. 本脚本幂等：建表使用 CREATE TABLE IF NOT EXISTS，可重复执行。
--   3. 脚本自带 USE，直接 `mysql < api_db_ddl_mysql_upgrade_to_0.2.0.sql`
--      即可；若你的控制面库不叫 open_bfe，先改下面这行的库名。
--   4. 表不存在时 api-server 也能启动（升级后不建表不会 fail-fast），
--      但访问日志白名单接口会因缺表报错，BFE 侧则按空白名单运行
--      （不采集任何头，行为与 v0.1.0 一致）。
-- ===========================================================================

USE `open_bfe`;

-- ---------------------------------------------------------------------------
-- 1. access_log_conf：访问日志头采集白名单（单例行，固定 id=1）
-- ---------------------------------------------------------------------------
-- 与 api_db_ddl_mysql.sql 中的定义逐字一致（列名、类型、注释、字符集）。
-- 与母版唯一的形式差异是 IF NOT EXISTS（母版走 DROP + CREATE 的全新安装路径）。
CREATE TABLE IF NOT EXISTS `access_log_conf` (
  `id` BIGINT NOT NULL AUTO_INCREMENT COMMENT '主键ID（固定 id=1，单行覆盖式存储）',
  `req_headers` TEXT NOT NULL COMMENT '请求头采集白名单 JSON 数组（元素为 HTTP 规范化形式，可为 [] 表示不采集）',
  `res_headers` TEXT NOT NULL COMMENT '响应头采集白名单 JSON 数组（元素为 HTTP 规范化形式，可为 [] 表示不采集）',
  `created_at` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  `updated_at` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '更新时间',
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='访问日志配置（mod_access_pb.data access_header 段数据源：请求/响应头采集白名单，单行覆盖式存储）';

-- 1.1 校验：应返回 1
SELECT COUNT(*) AS access_log_conf_created
FROM information_schema.TABLES
WHERE TABLE_SCHEMA = 'open_bfe'
  AND TABLE_NAME = 'access_log_conf';

-- 回滚（应急）：该表为 v0.2.0 新增，回退到 v0.1.0 时保留不影响启动
-- （v0.1.0 的 api-server 不读该表），如需彻底清理：
-- DROP TABLE IF EXISTS `access_log_conf`;