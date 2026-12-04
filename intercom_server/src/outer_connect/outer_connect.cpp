#include <poll.h>
#include <fcntl.h>
#include <cstring>
#include <unistd.h>
#include <string.h>
#include <iostream>
#include <sys/socket.h>
#include <netinet/in.h>
#include <sys/eventfd.h>

#include "outer_connect.h"


OuterConnect::EndPiont::EndPiont(uint16_t port)
{
	stop_fd = eventfd(0, EFD_CLOEXEC);
    server_fd = socket(AF_INET, SOCK_DGRAM, 0);
    if(server_fd < 0) return;
    port_base = port;
    int opt = 1;
    setsockopt(server_fd, SOL_SOCKET, SO_REUSEADDR, &opt, sizeof(opt)); // @suppress("Invalid arguments")

    sockaddr_in addr{};
    addr.sin_family = AF_INET;
    addr.sin_addr.s_addr = INADDR_ANY;
    addr.sin_port = htons(port);

    if(bind(server_fd, reinterpret_cast<sockaddr*>(&addr), sizeof(addr)) < 0) // @suppress("Invalid arguments")
    {
        close(server_fd);
        server_fd = -1;
        return;
    }

    int flags = fcntl(server_fd, F_GETFL, 0);
    {
    	close(server_fd);
        server_fd = -1;
        return;
    }

    if(fcntl(server_fd, F_SETFL, flags | O_NONBLOCK) < 0)
    {
    	close(server_fd);
        server_fd = -1;
        return;
    }
}


OuterConnect::EndPiont::~EndPiont()
{
    if (server_fd >= 0) close(server_fd);
}


OuterConnect::EndPiont::EndPiont(EndPiont&& other) noexcept : server_fd(other.server_fd)
{
    other.server_fd = -1;
}


OuterConnect::EndPiont& OuterConnect::EndPiont::operator=(EndPiont&& other) noexcept
{
    if(this != &other)
    {
        if(server_fd >= 0) close(server_fd);
        server_fd = other.server_fd;
        other.server_fd = -1;
    }
    return *this;
}


int OuterConnect::EndPiont::acceptClient()
{
    char buf[1024];
    socklen_t client_len = sizeof(client_addr_temp);
    pollfd fds[2] = {{server_fd, POLLIN, 0}, {stop_fd,   POLLIN, 0}};
	int r = poll(fds, 2, -1);
	if(r < 0) return -1;
	if(fds[1].revents & POLLIN) return -1;
	if(fds[0].revents & (POLLERR | POLLNVAL))  return -1;
	std::cout<<"receved"<<std::endl;
	ssize_t n = recvfrom(server_fd, buf, sizeof(buf), 0, reinterpret_cast<sockaddr*>(&client_addr_temp), &client_len); // @suppress("Invalid arguments")
    if(n <= 0) return -1;
    buf[n] = '\0';
    if(HANDSHAKE == std::string(buf, static_cast<std::size_t>(n))) // @suppress("Symbol is not resolved")
    {
    	client_num++;
    	std::string ret = std::to_string(port_base + client_num);
    	sendto(server_fd, ret.data(), ret.size(), 0,reinterpret_cast<sockaddr*>(&client_addr_temp), client_len); // @suppress("Invalid arguments")
    	return port_base + client_num;
    }
	return -1;
}


OuterConnect::OuterConnect(int client_port_in, sockaddr_in client_addr_in) :
		client_port(client_port_in), client_addr(client_addr_in), client_len(sizeof(client_addr_in))
{
	stop_fd = eventfd(0, EFD_CLOEXEC);
	if(client_port < 0) client_fd = -1;
	client_fd = socket(AF_INET, SOCK_DGRAM, 0);
	if(client_fd < 0) return;
	int opt = 1;
	setsockopt(client_fd, SOL_SOCKET, SO_REUSEADDR, &opt, sizeof(opt)); // @suppress("Invalid arguments")
	client_addr.sin_port = htons(client_port);
	int flags = fcntl(client_fd, F_GETFL, 0);
	if(flags < 0)
	{
		close(client_fd);
	    client_fd = -1;
	    return;
	}

	if(fcntl(client_fd, F_SETFL, flags | O_NONBLOCK) < 0)
	{
		close(client_fd);
		client_fd = -1;
		return;
	}
	std::string data = ACCEPT;
	data += ":" + std::to_string(client_port);
	ssize_t n = sendto(client_fd, data.data(), data.size(), 0, reinterpret_cast<const sockaddr*>(&client_addr), sizeof(client_addr));// @suppress("Invalid arguments")
	if(n <= 0)
	{
		close(client_fd);
		client_fd = -1;
		return;
	}
}


OuterConnect::~OuterConnect()
{
	if(client_port >= 0) close(client_fd);
}

OuterConnect::OuterConnect(OuterConnect&& other) noexcept : client_port(other.client_port), client_addr(other.client_addr), client_len(sizeof(other.client_addr))
{
    other.client_port = -1;
}

OuterConnect& OuterConnect::operator=(OuterConnect&& other) noexcept
{
    if(this != &other)
    {
    	if(client_fd >= 0) close(client_fd);
    	client_fd = other.client_fd;
    	other.client_fd = -1;
    }
    return *this;
}

OuterConnect OuterConnect::waitForConnectionRequest(uint16_t port)
{
    static EndPiont listener(port);
    if(listener.server_fd < 0) return OuterConnect(-1, listener.client_addr_temp);
    int client_port = listener.acceptClient();
    return OuterConnect(client_port, listener.client_addr_temp);
}


std::string OuterConnect::receiveData()
{
    char buf[1024];
    pollfd fds[2] = {{client_fd, POLLIN, 0}, {stop_fd,   POLLIN, 0}};
	int r = poll(fds, 2, -1);
	if(r < 0) return {};
	if(fds[1].revents & POLLIN) return {};
	if(fds[0].revents & (POLLERR | POLLNVAL)) return {};
    ssize_t n = recvfrom(client_fd, buf, sizeof(buf), 0, reinterpret_cast<sockaddr*>(&client_addr), &client_len); // @suppress("Invalid arguments")
    if(n <= 0) return {};
    buf[n] = '\0';
    return std::string(buf, static_cast<std::size_t>(n)); // @suppress("Symbol is not resolved")
}


void OuterConnect::sendData(const std::string data)
{
	sendto(client_fd, data.data(), data.size(), 0, reinterpret_cast<const sockaddr*>(&client_addr), sizeof(client_addr));// @suppress("Invalid arguments")
}

bool OuterConnect::check_socket()
{
	return (client_fd > 0 ? true : false);
}
