# Guia de Contribuição (Contributing)

Obrigado pelo interesse em contribuir com o **Google Search Console MCP Server**! 🎉

Este é um projeto de código aberto que visa democratizar o acesso e a análise de dados do Google Search Console através de LLMs e Model Context Protocol (MCP).

---

## Como Contribuir

### 1. Reportando Bugs ou Sugerindo Funcionalidades
- Verifique se a issue já foi reportada anteriormente na aba **Issues**.
- Se for uma nova questão, abra uma issue descrevendo detalhadamente o comportamento esperado, o comportamento atual e passos para reprodução.

### 2. Desenvolvimento Local
1. Faça um Fork do repositório.
2. Clone o seu fork:
   ```bash
   git clone https://github.com/SEU_USUARIO/gsc-mcp-server.git
   cd gsc-mcp-server
   ```
3. Instale as dependências:
   ```bash
   npm install
   ```
4. Crie o seu arquivo de ambiente:
   ```bash
   cp .env.example .env
   ```
5. Inicie em modo de desenvolvimento com hot-reload:
   ```bash
   npm run dev
   ```
6. Para compilar o TypeScript:
   ```bash
   npm run build
   ```

### 3. Boas Práticas de Commit e Código
- Escreva mensagens de commit claras e objetivas no padrão Conventional Commits (ex: `feat: add filter by device in query analytics`, `fix: correct regex parsing`).
- **NUNCA comite credenciais, segredos, IDs reais ou arquivos .env**.
- Mantenha o código limpo, tipado e com tratamento de erros robusto.

### 4. Enviando um Pull Request (PR)
- Crie uma branch com o nome da sua feature ou fix (`git checkout -b feature/minha-melhoria`).
- Certifique-se de que o build compila sem erros (`npm run build`).
- Envie seu PR com uma descrição detalhada das mudanças realizadas.
