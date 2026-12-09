# How customers reach you

This page tells how customers reach the help desk, and what you set up for each channel. See the [Docker Compose index](compose.md) for all pages.

## Contents

- [Channels](#channels)
  - [Email](#email)
  - [Web form](#web-form)
  - [API and MCP tools](#api-and-mcp-tools)
- [What works on a local install](#what-works-on-a-local-install)

## Channels

A customer reaches the help desk in one of three ways: by email, with the web form, or through a person or a tool that uses the API or the MCP tools. Each way makes a ticket in the helpdesk. The table gives the first view.

| Channel | What the customer does | What you set up | Works on `localhost` |
| ------- | ---------------------- | --------------- | -------------------- |
| Email | Sends an email to a support address. | The SES provider, a domain with an MX record, a public HTTPS endpoint for the SNS notice, and the settings of the helpdesk. | No |
| Web form | Opens the page `/support` and sends the form. | The override file `compose.webform.yaml` and a secure context. | Yes |
| API and MCP tools | An agent or a tool makes the ticket with a token. | A client or a role with the helpdesk scopes. | Yes |

### Email

The customer sends an email to a support address. The email service receives it through Amazon SES. The helpdesk reads it and makes a ticket, or adds a message to an existing ticket. The helpdesk sends each reply through the email service.

What you set up:

- Use the SES provider: `EMAIL_PROVIDER=ses` (see [Select the email provider](email.md#select-the-email-provider)).
- Turn on inbound email in the email service: `EMAIL_INBOUND_ENABLED=true`, and the S3 settings for the raw messages (see [Inbound email](email.md#inbound-email)).
- Start the stack with the override file `compose.ses.yaml`. It publishes the port of the email service for the SNS notice.
- Put a TLS reverse proxy in front of the email service. SNS sends the notice to a public HTTPS endpoint. See [SES provider](email.md#ses-provider).
- Make a domain with an MX record that points to SES, and a receipt rule in SES (see [AWS setup steps](email.md#aws-setup-steps)).
- Set `HELPDESK_INBOUND_ADDRESSES` in `.env` to the support addresses, with a comma between the items (see [Inbound email in the helpdesk](helpdesk.md#inbound-email-in-the-helpdesk)).
- Make the sender rule of step 9 of the [install procedure](install.md#step-9-make-the-sender-rules) for `HELPDESK_EMAIL_FROM`. Without it, each reply fails with `sender_not_allowed`.

Limit: this channel does not work on `localhost`. SNS cannot reach a local host, and a local install has no domain with an MX record. With the profile `mailpit`, the helpdesk sends replies to Mailpit only, and it receives no email. For the settings of the helpdesk image, see [`docs/inbound-email.md`](https://github.com/techorionai/constellation-helpdesk/blob/v0.19.0/docs/inbound-email.md) of `constellation-helpdesk` at the tag `v0.19.0`.

### Web form

The customer opens `<HELPDESK_PUBLIC_BASE_URL>/support`, fills in the form, and sends it. The helpdesk makes a ticket with the channel `web`. The customer needs no account.

What you set up:

- Make the challenge key and set `HELPDESK_WEBFORM_KEY_FILE` in `.env`. The install procedure does this in steps 3 and 4.
- Start the helpdesk with the override file: `docker compose -f compose.yaml -f compose.webform.yaml up -d`. Use the same 2 `-f` options in each later `docker compose` command that changes the helpdesk.
- Use a secure context. The page needs `crypto.subtle`, so `HELPDESK_PUBLIC_BASE_URL` must be `localhost` or an `https://` URL. On plain HTTP to another host, the page shows an error.
- For a public install, put a TLS reverse proxy in front of the helpdesk and set `HELPDESK_TRUSTED_PROXIES`.

The web form works on a local install. Open `http://localhost:8081/support`. The address of a request is not verified, and the helpdesk sends no email after a request. For all settings and limits, see [Web form in the helpdesk](helpdesk.md#web-form-in-the-helpdesk) and [`docs/web-form.md`](https://github.com/techorionai/constellation-helpdesk/blob/v0.19.0/docs/web-form.md) of `constellation-helpdesk` at the tag `v0.19.0`.

### API and MCP tools

An agent, a script, or an AI tool makes and reads tickets with the API on `/v1/` of the helpdesk port. The helpdesk also has an MCP server at `POST /mcp`. Each call needs a token of identity with the audience `helpdesk`. The scopes of the token set what the caller can do.

What you set up:

- Give a person the role `helpdesk:support_agent` or `helpdesk:admin` (see [Roles](identity.md#roles)), or make a service client with the scopes that the work needs (see [Service clients](clients.md#service-clients)).
- For a public install, set `HELPDESK_PUBLIC_BASE_URL` to the `https://` URL and put a TLS reverse proxy in front of the helpdesk. The proxy must forward all paths of this origin, also `/mcp` and `/.well-known/`.
- For an AI gateway, see the notes in [Helpdesk service](helpdesk.md#helpdesk-service) and [`docs/mcp.md`](https://github.com/techorionai/constellation-helpdesk/blob/v0.19.0/docs/mcp.md) of `constellation-helpdesk` at the tag `v0.19.0`.

This channel works on a local install, because the helpdesk port is on `localhost`.

## What works on a local install

The install procedure runs the platform on `localhost` with Mailpit. On this install:

- The web form works at `http://localhost:8081/support`.
- The API and the MCP tools work with a token of identity.
- Inbound email does not work. Use the web form to test the path from a customer to a ticket.
- Email from the platform goes to Mailpit at `http://127.0.0.1:8025`. No email goes to a real address.

To receive email from customers, use a host with a public name and the settings of the [email channel](#email).
