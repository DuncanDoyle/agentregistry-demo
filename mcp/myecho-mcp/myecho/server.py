from mcp.server.fastmcp import FastMCP

mcp = FastMCP("myecho-mcp")


@mcp.tool()
def echo(message: str) -> str:
    """Echo the given message back unchanged.

    Args:
        message: The message to echo.

    Returns:
        The same message.
    """
    return message


if __name__ == "__main__":
    mcp.run()
