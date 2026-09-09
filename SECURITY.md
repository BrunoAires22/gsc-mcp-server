# Política de Segurança (Security Policy)

Levamos a segurança deste projeto muito a sério. Como este servidor MCP lida com dados de busca do Google Search Console e credenciais de nuvem (GCP), seguimos as melhores práticas de **DevSecOps** e **Zero-Trust**.

---

## 1. Diretrizes de Segurança do Repositório

- **Nenhuma credencial no repositório**: Arquivos `.env`, chaves de Service Account (`.json`) e tokens OAuth **nunca** devem ser commitados.
- **Armazenamento Seguro em Produção**: No Google Cloud Run, todos os segredos são obrigatoriamente gerenciados via **Google Cloud Secret Manager** e montados como variáveis de ambiente em tempo de execução.
- **Proteção do Endpoint SSE**: O servidor suporta e recomenda fortemente a ativação do parâmetro `MCP_API_KEY`. Quando ativado, conexões sem o token autorizado via parâmetro de query (`?apiKey=...`) ou cabeçalho HTTP (`X-API-Key` / `Authorization`) são rejeitadas com código HTTP `401 Unauthorized`.
- **Princípio do Menor Privilégio**: Recomendamos utilizar o escopo mínimo somente-leitura (`https://www.googleapis.com/auth/webmasters.readonly`).

---

## 2. Reportando Vulnerabilidades

Se você descobrir uma vulnerabilidade de segurança neste projeto:

1. **NÃO abra uma issue pública** no GitHub.
2. Reporte a vulnerabilidade de forma privada criando um [Security Advisory no GitHub](https://github.com/) ou entrando em contato com os mantenedores.
3. Inclua o máximo de detalhes possível:
   - Descrição da vulnerabilidade.
   - Passos para reprodução (Proof of Concept).
   - Possível impacto e sugestão de correção.

Responderemos com agilidade para investigar e disponibilizar uma correção.
