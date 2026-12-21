// Managed by VPS Manager CLI
// Project: {{PROJECT_NAME}} (Node.js)
module.exports = {
  apps: [
    {
      name: "{{PM2_NAME}}",
      cwd: "{{APP_CWD}}",
      script: "{{APP_SCRIPT}}",
      args: "{{APP_ARGS}}",
      interpreter: "{{NODE_BIN}}",
      exec_mode: "{{EXEC_MODE}}",
      instances: {{INSTANCES}},
      autorestart: true,
      watch: false,
      max_memory_restart: "{{MAX_MEMORY_RESTART}}",
      env: {
        NODE_ENV: "production",
        PORT: "{{APP_PORT}}"
      },
      out_file: "{{OUT_LOG}}",
      error_file: "{{ERR_LOG}}",
      merge_logs: true,
      time: true
    }
  ]
};
